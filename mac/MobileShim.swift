import WebKit

// Touch + on-screen keyboard for the device preview (no Xcode/simulator needed). Active only when the page UA says
// "Mobile", which only happens while a phone/tablet preset is on, so desktop browsing is untouched.
enum MobileShim {
    static func script() -> WKUserScript { WKUserScript(source: js, injectionTime: .atDocumentStart, forMainFrameOnly: true) }
    static let js = #"""
(() => {
  if (!/Mobile/.test(navigator.userAgent) || window.__fbMobile) return;
  window.__fbMobile = true;
  const def = (o, k, v) => { try { Object.defineProperty(o, k, { get: () => v, configurable: true }); } catch (e) {} };
  def(navigator, 'maxTouchPoints', 5);
  window.ontouchstart = null;
  const mm = window.matchMedia.bind(window);
  const fake = (r, q, m) => { const o = Object.create(r); Object.defineProperty(o, 'matches', { value: m }); Object.defineProperty(o, 'media', { value: q }); return o; };
  window.matchMedia = q => {
    const r = mm(q);
    if (/pointer:\s*coarse|any-pointer:\s*coarse|hover:\s*none/.test(q)) return fake(r, q, true);
    if (/pointer:\s*fine|hover:\s*hover/.test(q)) return fake(r, q, false);
    return r;
  };
  // mouse -> touch
  let down = false;
  const fire = (type, e) => {
    const t = new Touch({ identifier: 1, target: e.target, clientX: e.clientX, clientY: e.clientY, pageX: e.pageX, pageY: e.pageY, screenX: e.screenX, screenY: e.screenY });
    const list = type === 'touchend' ? [] : [t];
    e.target.dispatchEvent(new TouchEvent(type, { bubbles: true, cancelable: true, touches: list, targetTouches: list, changedTouches: [t] }));
  };
  addEventListener('mousedown', e => { if (e.button === 0) { down = true; fire('touchstart', e); } }, true);
  addEventListener('mousemove', e => { if (down) fire('touchmove', e); }, true);
  addEventListener('mouseup', e => { if (down) { down = false; fire('touchend', e); } }, true);

  // on-screen keyboard
  const editable = el => el && (el.isContentEditable || (el.tagName === 'TEXTAREA') ||
    (el.tagName === 'INPUT' && !/^(button|submit|checkbox|radio|file|range|color|image|reset)$/i.test(el.type)));
  const rows = [['q','w','e','r','t','y','u','i','o','p'],['a','s','d','f','g','h','j','k','l'],['⇧','z','x','c','v','b','n','m','⌫'],['123','space','return']];
  const num = [['1','2','3','4','5','6','7','8','9','0'],['-','/',':',';','(',')','$','&','@','"'],['.',',','?','!',"'",'⌫'],['ABC','space','return']];
  let kb, shift = false, mode = 'abc', target = null;
  const insert = s => {
    const el = target; if (!el) return;
    el.focus();
    if (el.isContentEditable) { document.execCommand('insertText', false, s); return; }
    const a = el.selectionStart ?? el.value.length, b = el.selectionEnd ?? a;
    const set = Object.getOwnPropertyDescriptor(Object.getPrototypeOf(el), 'value').set;
    set.call(el, el.value.slice(0, a) + s + el.value.slice(b));
    try { el.setSelectionRange(a + s.length, a + s.length); } catch (e) {}
    el.dispatchEvent(new InputEvent('input', { bubbles: true, data: s, inputType: 'insertText' }));
  };
  const back = () => {
    const el = target; if (!el) return;
    if (el.isContentEditable) { document.execCommand('delete'); return; }
    const a = el.selectionStart ?? 0, b = el.selectionEnd ?? a;
    const set = Object.getOwnPropertyDescriptor(Object.getPrototypeOf(el), 'value').set;
    const from = a === b ? Math.max(0, a - 1) : a;
    set.call(el, el.value.slice(0, from) + el.value.slice(b));
    try { el.setSelectionRange(from, from); } catch (e) {}
    el.dispatchEvent(new InputEvent('input', { bubbles: true, inputType: 'deleteContentBackward' }));
  };
  const build = () => {
    kb.innerHTML = '';
    (mode === 'abc' ? rows : num).forEach(r => {
      const d = document.createElement('div'); d.style.cssText = 'display:flex;gap:5px;justify-content:center;margin:6px 3px';
      r.forEach(k => {
        const b = document.createElement('button');
        const wide = k.length > 1 && k !== 'space';
        b.textContent = k === 'space' ? 'space' : (mode === 'abc' && shift && k.length === 1 ? k.toUpperCase() : k);
        b.style.cssText = `all:unset;flex:${k === 'space' ? 5 : wide ? 1.5 : 1};text-align:center;padding:11px 0;border-radius:5px;background:${wide ? '#adb3bc' : '#fff'};color:#000;font:16px -apple-system,sans-serif;box-shadow:0 1px 0 #898a8d;cursor:pointer`;
        b.addEventListener('mousedown', e => { e.preventDefault(); e.stopPropagation(); }, true);
        b.addEventListener('click', e => {
          e.preventDefault(); e.stopPropagation();
          if (k === '⇧') { shift = !shift; build(); }
          else if (k === '⌫') back();
          else if (k === '123') { mode = 'num'; build(); }
          else if (k === 'ABC') { mode = 'abc'; build(); }
          else if (k === 'space') insert(' ');
          else if (k === 'return') { if (target && target.tagName === 'TEXTAREA') insert('\n'); else { const f = target && target.form; target && target.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', code: 'Enter', keyCode: 13, bubbles: true })); if (f) (f.requestSubmit ? f.requestSubmit() : f.submit()); hide(); } }
          else { insert(mode === 'abc' && shift ? k.toUpperCase() : k); if (shift) { shift = false; build(); } }
        }, true);
        d.appendChild(b);
      });
      kb.appendChild(d);
    });
  };
  const show = el => {
    target = el;
    if (!kb) {
      kb = document.createElement('div'); kb.id = '__fb_kb';
      kb.style.cssText = 'position:fixed;left:0;right:0;bottom:0;z-index:2147483647;background:#d1d4d9;padding:4px 0 14px;user-select:none;-webkit-user-select:none';
      document.documentElement.appendChild(kb);
    }
    build(); kb.style.display = 'block';
    document.documentElement.style.paddingBottom = kb.offsetHeight + 'px';
    el.scrollIntoView({ block: 'center' });
    window.__fbKeyboard = true;
  };
  const hide = () => { if (kb) kb.style.display = 'none'; document.documentElement.style.paddingBottom = ''; window.__fbKeyboard = false; };
  const real = e => (e.composedPath && e.composedPath()[0]) || e.target;
  addEventListener('focusin', e => { const t = real(e); if (editable(t)) show(t); }, true);
  addEventListener('mousedown', e => { if (kb && kb.style.display !== 'none' && !kb.contains(real(e)) && !editable(real(e))) hide(); }, true);
})();
"""#
}
