/*
 * Detect the known HID report-type bug using decoded Thumb operands.
 * Read-only scanner: output is a state and the file offset of the immediate.
 * No general-purpose binary editing and no claim of support for AArch64 ELFs.
 */
#include <capstone/capstone.h>
#include <inttypes.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

enum { MAX_SEGMENTS = 128, WINDOW = 26, INSTRUCTIONS = 12 };
#define MAX_FILE (128u * 1024u * 1024u)

struct segment { uint32_t offset, vaddr, length; };
struct image {
    const uint8_t *bytes;
    size_t size, count;
    struct segment segments[MAX_SEGMENTS];
};
struct match { size_t offset; bool fixed; };

static uint16_t u16(const uint8_t *p)
{
    return (uint16_t)(p[0] | ((uint16_t)p[1] << 8));
}

static uint32_t u32(const uint8_t *p)
{
    return (uint32_t)u16(p) | ((uint32_t)u16(p + 2) << 16);
}

static bool in_file(size_t length, uint64_t off, uint64_t size)
{
    return off <= length && size <= length - off;
}

static bool parse_elf(struct image *im)
{
    const uint8_t *b = im->bytes;
    if (im->size < 52 || memcmp(b, "\x7f" "ELF\x01\x01\x01", 7) ||
        u16(b + 16) != 3 || u16(b + 18) != 40 || u32(b + 20) != 1 ||
        u16(b + 40) != 52 || u16(b + 42) != 32)
        return false;
    uint32_t phoff = u32(b + 28);
    uint16_t n = u16(b + 44);
    if (phoff < 52 || n == 0 || n > MAX_SEGMENTS || !in_file(im->size, phoff, n * 32u))
        return false;
    for (unsigned i = 0; i < n; ++i) {
        const uint8_t *p = b + phoff + i * 32u;
        if (u32(p) != 1) continue; /* PT_LOAD */
        uint32_t off = u32(p + 4), va = u32(p + 8);
        uint32_t len = u32(p + 16), mem = u32(p + 20), flags = u32(p + 24);
        if (!in_file(im->size, off, len) || len > mem ||
            (uint64_t)va + mem > UINT64_C(0x100000000))
            return false;
        if (!(flags & 1) || len < 2) continue; /* PF_X */
        if ((off ^ va) & 1u) return false;
        for (size_t j = 0; j < im->count; ++j) {
            const struct segment *s = &im->segments[j];
            if ((uint64_t)off < (uint64_t)s->offset + s->length &&
                (uint64_t)s->offset < (uint64_t)off + len)
                return false; /* overlapping executable file mappings */
            if ((uint64_t)va < (uint64_t)s->vaddr + s->length &&
                (uint64_t)s->vaddr < (uint64_t)va + len)
                return false;
        }
        im->segments[im->count++] = (struct segment){off, va, len};
    }
    return im->count != 0;
}

static bool executable(const struct image *im, uint64_t address)
{
    if (address & 1u) return false;
    for (size_t i = 0; i < im->count; ++i) {
        const struct segment *s = &im->segments[i];
        if (address >= s->vaddr && address + 2 <= (uint64_t)s->vaddr + s->length)
            return true;
    }
    return false;
}

static const cs_arm *operands(const cs_insn *ins, unsigned id,
                              unsigned count, unsigned width)
{
    if (ins->id != id || ins->size != width || !ins->detail) return NULL;
    const cs_arm *a = &ins->detail->arm;
    if (a->cc != ARM_CC_AL || a->writeback || a->op_count != count) return NULL;
    for (unsigned i = 0; i < count; ++i)
        if (a->operands[i].shift.type != ARM_SFT_INVALID || a->operands[i].subtracted)
            return NULL;
    return a;
}

static bool reg(const cs_arm_op *o, int r)
{
    return o->type == ARM_OP_REG && o->reg == r;
}

static bool memory(const cs_insn *ins, unsigned id, int value, int base, int disp)
{
    const cs_arm *a = operands(ins, id, 2, 2);
    return a && !a->update_flags && reg(&a->operands[0], value) &&
           a->operands[1].type == ARM_OP_MEM &&
           (int)a->operands[1].mem.base == base &&
           a->operands[1].mem.index == ARM_REG_INVALID &&
           a->operands[1].mem.disp == disp;
}

static bool mov_imm(const cs_insn *ins, int r, int imm)
{
    const cs_arm *a = operands(ins, ARM_INS_MOV, 2, 2);
    return a && a->update_flags && reg(&a->operands[0], r) &&
           a->operands[1].type == ARM_OP_IMM && a->operands[1].imm == imm;
}

static bool branch(const cs_insn *ins, unsigned id, unsigned width, uint32_t *target)
{
    const cs_arm *a = operands(ins, id, 1, width);
    if (!a || a->update_flags || a->operands[0].type != ARM_OP_IMM) return false;
    *target = (uint32_t)a->operands[0].imm;
    return true;
}

static bool candidate(const struct image *im, const cs_insn *ins, uint64_t va,
                      size_t offset, struct match *m)
{
    /* Function-call arguments retain the ARM ABI registers. Only the frame
       register, scratch register and overwritten argument temporary may vary. */
    const cs_arm *first = operands(ins, ARM_INS_LDR, 2, 2);
    const cs_arm *load = operands(ins + 4, ARM_INS_LDR, 2, 2);
    const cs_arm *report = operands(ins + 5, ARM_INS_MOV, 2, 2);
    if (!first || !load || !report ||
        first->operands[1].type != ARM_OP_MEM ||
        load->operands[0].type != ARM_OP_REG ||
        report->operands[0].type != ARM_OP_REG ||
        report->operands[1].type != ARM_OP_IMM)
        return false;
    int frame = first->operands[1].mem.base;
    int scratch = load->operands[0].reg;
    int tmp = report->operands[0].reg;
    int type = report->operands[1].imm;
    if (frame < ARM_REG_R4 || frame > ARM_REG_R7 ||
        scratch < ARM_REG_R3 || scratch > ARM_REG_R7 || scratch == frame ||
        tmp < ARM_REG_R0 || tmp > ARM_REG_R2 || (type != 2 && type != 3))
        return false;
    uint32_t call, skip;
    if (!memory(ins, ARM_INS_LDR, ARM_REG_R0, frame, 16) ||
        !branch(ins + 1, ARM_INS_BL, 4, &call) ||
        !mov_imm(ins + 2, ARM_REG_R3, 1) ||
        !branch(ins + 3, ARM_INS_B, 2, &skip) ||
        !memory(ins + 4, ARM_INS_LDR, scratch, frame, 8) ||
        !mov_imm(ins + 5, tmp, type) ||
        !memory(ins + 6, ARM_INS_STRH, tmp, scratch, 6) ||
        !memory(ins + 7, ARM_INS_LDR, scratch, frame, 24) ||
        !memory(ins + 8, ARM_INS_LDRB, scratch, scratch, 4) ||
        !memory(ins + 9, ARM_INS_LDR, ARM_REG_R2, frame, 8) ||
        !memory(ins + 10, ARM_INS_LDR, ARM_REG_R1, frame, 28))
        return false;
    const cs_arm *last = operands(ins + 11, ARM_INS_MOV, 2, 2);
    if (!last || last->update_flags || !reg(&last->operands[0], ARM_REG_R0) ||
        !reg(&last->operands[1], scratch))
        return false;

    /* The observed branch skips over the report path. Require a nearby
       forward target, valid executable call target, and exact patch encoding. */
    if (!executable(im, call) || !executable(im, skip) ||
        (call >= va && call < va + WINDOW) ||
        skip < va + WINDOW || skip > va + 128)
        return false;
    size_t patch = (size_t)(ins[5].address - va) + offset;
    if (patch != offset + 12 || !in_file(im->size, patch, 2) ||
        u16(im->bytes + patch) != (uint16_t)(0x2000u | ((tmp - ARM_REG_R0) << 8) | type))
        return false;
    m->offset = patch;
    m->fixed = type == 2;
    return true;
}

static int scan(const struct image *im)
{
    csh handle;
    if (cs_open(CS_ARCH_ARM, CS_MODE_THUMB | CS_MODE_LITTLE_ENDIAN, &handle) != CS_ERR_OK)
        return 2;
    if (cs_option(handle, CS_OPT_DETAIL, CS_OPT_ON) != CS_ERR_OK) {
        cs_close(&handle);
        return 2;
    }
    struct match result = {0, false};
    unsigned hits = 0;
    for (size_t i = 0; i < im->count && hits < 2; ++i) {
        const struct segment *s = &im->segments[i];
        for (uint64_t rel = s->vaddr & 1u; rel + WINDOW <= s->length; rel += 2) {
            size_t off = s->offset + (size_t)rel;
            uint64_t va = s->vaddr + rel;
            /* Cheap prefilter: Thumb LDR r0,[Rn,#16]. Capstone determines
               actual instruction and operands before any match is accepted. */
            if ((u16(im->bytes + off) & 0xffc7u) != 0x6900u) continue;
            cs_insn *ins = NULL;
            size_t count = cs_disasm(handle, im->bytes + off, WINDOW, va, INSTRUCTIONS, &ins);
            struct match m;
            bool matched = count == INSTRUCTIONS && candidate(im, ins, va, off, &m);
            if (count) cs_free(ins, count);
            if (matched) {
                result = m;
                if (++hits == 2) break;
            }
        }
    }
    cs_close(&handle);
    if (hits != 1) {
        fprintf(stderr, "Expected exactly one recognizable HID instruction sequence (found %u%s).\n",
                hits, hits == 2 ? " or more" : "");
        return 1;
    }
    printf("%s %zu\n", result.fixed ? "fixed" : "candidate", result.offset);
    return 0;
}

int main(int argc, char **argv)
{
    if (argc != 2) {
        fprintf(stderr, "Usage: hid-scan LIBRARY\n");
        return 2;
    }
    FILE *f = fopen(argv[1], "rb");
    struct stat st;
    if (!f || fstat(fileno(f), &st) || !S_ISREG(st.st_mode) ||
        st.st_size < 52 || (uint64_t)st.st_size > MAX_FILE) {
        fprintf(stderr, "Unsupported input file.\n");
        if (f) fclose(f);
        return 1;
    }
    size_t length = (size_t)st.st_size;
    uint8_t *data = malloc(length);
    if (!data || fread(data, 1, length, f) != length || fgetc(f) != EOF || ferror(f)) {
        fprintf(stderr, "Could not safely read input.\n");
        free(data);
        fclose(f);
        return 1;
    }
    fclose(f);
    struct image im = {.bytes = data, .size = length};
    int status;
    if (!parse_elf(&im)) {
        fprintf(stderr, "Unsupported or invalid ARM ELF32 executable segments.\n");
        status = 1;
    } else {
        status = scan(&im);
    }
    free(data);
    return status;
}
