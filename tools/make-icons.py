import struct, zlib
from pathlib import Path
def png(size, path):
    def chunk(t, data):
        return struct.pack('>I',len(data))+t+data+struct.pack('>I',zlib.crc32(t+data)&0xffffffff)
    def segment(x,y,a,b,c,d):
        u,v=c-a,d-b
        t=max(0,min(1,((x-a)*u+(y-b)*v)/(u*u+v*v)))
        return (x-a-t*u)**2+(y-b-t*v)**2
    strokes=[(.50,.20,.50,.80),(.50,.20,.69,.36),(.69,.36,.33,.68),(.50,.80,.69,.64),(.69,.64,.33,.32)]
    rows=[]
    for j in range(size):
        row=bytearray([0])
        for i in range(size):
            x,y=(i+.5)/size,(j+.5)/size
            rgb=(245,249,255) if any(segment(x,y,*s)<.026**2 for s in strokes) else (31,88,157)
            row.extend(rgb)
        rows.append(row)
    Path(path).write_bytes(b'\x89PNG\r\n\x1a\n'+chunk(b'IHDR',struct.pack('>IIBBBBB',size,size,8,2,0,0,0))+chunk(b'IDAT',zlib.compress(b''.join(rows)))+chunk(b'IEND',b''))
png(80,'app/icon.png')
png(130,'app/largeIcon.png')
png(160,'icon160.png')
