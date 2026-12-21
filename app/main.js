(function () {
  'use strict';
  var base = 'luna://org.webosbrew.hbchannel.service/';
  var script = '/media/developer/apps/usr/palm/applications/com.github.rf1705.bluetoothhidfix/patch.sh';
  var busy = false, bridge = null, state = 'unknown', enabled = false, prepared = false, reachable = false;
  function el(id) { return document.getElementById(id); }
  function text(id, value) { el(id).textContent = value; }
  function buttons() {
    el('enable').disabled = busy || !reachable || (enabled && prepared) || (state !== 'supported' && state !== 'candidate');
    el('disable').disabled = busy || !reachable || !enabled;
    el('refresh').disabled = busy;
  }
  function request(method, payload, callback) {
    var finished = false, timer;
    function done(error, result) {
      if (finished) return; finished = true; clearTimeout(timer);
      if (bridge) { try { bridge.cancel(); } catch (_) {} bridge = null; }
      callback(error, result);
    }
    try {
      bridge = new PalmServiceBridge();
      bridge.onservicecallback = function (raw) {
        try {
          var result = JSON.parse(raw);
          done(result.returnValue === false ? (result.stderrString || result.errorText || 'Request failed') : null, result);
        } catch (e) { done(String(e)); }
      };
      timer = setTimeout(function () { done('Homebrew Channel request timed out.'); }, 120000);
      bridge.call(base + method, JSON.stringify(payload));
    } catch (e) { done(String(e)); }
  }
  function exec(action, callback) {
    if (['--status','--enable','--disable'].indexOf(action) < 0) return;
    request('exec', {command: '/bin/sh ' + script + ' ' + action}, callback);
  }
  function refresh(keepMessage) {
    busy = true; buttons();
    if (!keepMessage) text('message', 'Checking firmware…');
    exec('--status', function (err, result) {
      busy = false; reachable = !err;
      if (err) {
        state = 'unknown'; enabled = false; prepared = false;
        text('state', 'Root service unavailable');
        text('detail', 'Requires a rooted Homebrew Channel with access to its local service.');
        text('enabled', 'Unknown'); text('hash', ''); text('log', ''); text('message', err);
      } else {
        var out = result.stdoutString || '';
        var match = /^state=(\w+)/m.exec(out);
        state = match ? match[1] : 'unknown';
        enabled = /^enabled=yes$/m.test(out);
        prepared = /^prepared=yes$/m.test(out);
        el('enable').textContent = state === 'candidate' ? 'Enable experimental fix' : 'Enable on boot';
        text('state', ({supported:'Hardware-tested firmware',candidate:'Experimental firmware match',patched:'Patched library visible',stockfixed:'Corrected instruction detected',unsupported:'Unsupported firmware',unavailable:'Scanner unavailable'})[state] || 'Unknown');
        text('detail', ({unsupported:'No unique recognizable HID instruction sequence; no patch will be applied.',unavailable:'The native Capstone scanner could not run on this device. No patch will be prepared.',candidate:'A unique matching ARM/Thumb instruction sequence was found. This firmware has not been hardware-tested; enable only if you accept the risk.',patched:'Prepared patched library is visible.',stockfixed:'The recognized sequence already contains the corrected instruction.',supported:'The library matches the hardware-tested firmware hash.'})[state] || 'Unable to verify firmware.');
        text('enabled', enabled ? (prepared ? 'Enabled on next boot' : 'Previous firmware configured; prepare again') : 'Disabled on next boot');
        text('hash', ( /^sha256=(.*)$/m.exec(out) || ['', ''])[1]);
        text('log', out.indexOf('Last boot: ') >= 0 ? out.slice(out.indexOf('Last boot: ')) : '');
        if (!keepMessage) text('message', '');
      }
      buttons();
      if (document.activeElement === document.body || document.activeElement.disabled) {
        (el('enable').disabled ? (el('disable').disabled ? el('refresh') : el('disable')) : el('enable')).focus();
      }
    });
  }
  function change(action) {
    if (busy) return;
    busy = true; buttons();
    text('message','Saving startup configuration…');
    exec(action, function (err, result) {
      text('message', err || (result.stdoutString || 'Saved.') + ' Please reboot the TV.');
      refresh(true);
    });
  }
  el('enable').onclick = function () { change('--enable'); };
  el('disable').onclick = function () { change('--disable'); };
  el('refresh').onclick = function () { refresh(false); };
  document.addEventListener('keydown', function (event) {
    if ([37,38,39,40].indexOf(event.keyCode) < 0) return;
    var list = Array.prototype.filter.call(document.querySelectorAll('button'), function (b) { return !b.disabled; });
    if (!list.length) return;
    var i = list.indexOf(document.activeElement);
    var direction = event.keyCode === 37 || event.keyCode === 38 ? -1 : 1;
    list[(i < 0 ? 0 : (i + direction + list.length) % list.length)].focus();
    event.preventDefault();
  });
  refresh(false);
}());
