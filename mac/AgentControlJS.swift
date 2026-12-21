import Foundation

// The page-side half of Agent Control: window.__fb. It is installed as a WKUserScript (document start, main frame only)
// while Agent Control is on, records JS errors, console.error/warn, unhandled rejections and fetch/XHR outcomes, and holds
// the helpers the MCP tools call through the "eval" op (selectors, roles, names, outline, click, fill, wait, assert).
// Raw string: write JS as is; only \#( would interpolate.
enum AgentControlJS {
    static let helpers = #"""
(function(){
if(window.__fb)return;
var LOG=[],MAX=400,pending=0,lastNet=Date.now(),lastMut=Date.now();
function now(){return Date.now()}
function push(o){try{o.t=now();LOG.push(o);if(LOG.length>MAX)LOG.shift()}catch(e){}}
function str(a){try{return typeof a==='string'?a:(a&&a.stack)||JSON.stringify(a)}catch(e){return String(a)}}
['error','warn'].forEach(function(k){var o=console[k];console[k]=function(){try{push({type:'console.'+k,msg:Array.prototype.map.call(arguments,str).join(' ').slice(0,500)})}catch(e){}return o.apply(this,arguments)}});
window.addEventListener('error',function(e){
  if(e.target&&e.target!==window&&e.target.tagName){push({type:'resource',tag:e.target.tagName,url:String(e.target.src||e.target.href||'').slice(0,300)})}
  else push({type:'error',msg:String(e.message).slice(0,500),src:String(e.filename||'').slice(0,200),line:e.lineno})},true);
window.addEventListener('unhandledrejection',function(e){push({type:'unhandledrejection',msg:str(e.reason).slice(0,500)})});
function done(){pending--;if(pending<0)pending=0;lastNet=now()}
var of=window.fetch;
if(of)window.fetch=function(i,init){var u,m,s=now();try{u=typeof i==='string'?i:(i&&i.url)||String(i);m=(init&&init.method)||(i&&i.method)||'GET'}catch(e){u='?';m='GET'}
  pending++;
  return of.apply(this,arguments).then(function(r){done();push({type:'net',kind:'fetch',method:m,url:String(u).slice(0,300),status:r.status,ms:now()-s});return r},
    function(e){done();push({type:'net',kind:'fetch',method:m,url:String(u).slice(0,300),status:0,ms:now()-s,err:String(e).slice(0,200)});throw e})};
var xo=XMLHttpRequest.prototype.open,xs=XMLHttpRequest.prototype.send;
XMLHttpRequest.prototype.open=function(m,u){try{this.__fb={m:String(m),u:String(u)}}catch(e){}return xo.apply(this,arguments)};
XMLHttpRequest.prototype.send=function(){var x=this,s=now();
  if(x.__fb){pending++;x.addEventListener('loadend',function(){done();push({type:'net',kind:'xhr',method:x.__fb.m,url:x.__fb.u.slice(0,300),status:x.status,ms:now()-s})})}
  return xs.apply(this,arguments)};
try{new MutationObserver(function(){lastMut=now()}).observe(document,{childList:true,subtree:true,attributes:true,characterData:true})}catch(e){}

function clean(s){return String(s==null?'':s).replace(/\s+/g,' ').trim()}
function cut(s,n){s=clean(s);return s.length>n?s.slice(0,n-1)+'…':s}
function esc(s){return window.CSS&&CSS.escape?CSS.escape(s):String(s).replace(/[^\w-]/g,'\\$&')}
function qall(q){try{return document.querySelectorAll(q)}catch(e){return []}}
function uniq(q,el){var l=qall(q);return l.length===1&&l[0]===el}
function sel(el){
  if(el===document.body)return 'body';
  if(el.id&&uniq('#'+esc(el.id),el))return '#'+esc(el.id);
  var tid=el.getAttribute('data-testid');if(tid){var q='[data-testid="'+tid.replace(/"/g,'\\"')+'"]';if(uniq(q,el))return q}
  var nm=el.getAttribute('name');
  if(nm&&/^(input|select|textarea|button)$/i.test(el.tagName)){var q2=el.tagName.toLowerCase()+'[name="'+nm.replace(/"/g,'\\"')+'"]';if(uniq(q2,el))return q2}
  var parts=[],e=el;
  while(e&&e.nodeType===1&&e!==document.documentElement){
    if(e.id&&uniq('#'+esc(e.id),e)){parts.unshift('#'+esc(e.id));break}
    if(e===document.body){parts.unshift('body');break}
    var p=e.parentNode,tag=e.tagName.toLowerCase(),n=0,idx=0;
    if(p&&p.firstElementChild){for(var c=p.firstElementChild;c;c=c.nextElementSibling){if(c.tagName===e.tagName){n++;if(c===e)idx=n}}}
    parts.unshift(n>1?tag+':nth-of-type('+idx+')':tag);e=p
  }
  return parts.join(' > ')
}
var LAND={header:'banner',nav:'navigation',main:'main',aside:'complementary',footer:'contentinfo',form:'form',dialog:'dialog'};
function roleOf(el){
  var r=el.getAttribute('role');if(r)return r.split(' ')[0];
  var t=el.tagName.toLowerCase();
  if(t==='a')return el.hasAttribute('href')?'link':null;
  if(/^h[1-6]$/.test(t))return 'heading';
  if(t==='button'||t==='summary')return 'button';
  if(t==='input'){var ty=(el.type||'text').toLowerCase();
    return /^(button|submit|reset|image)$/.test(ty)?'button':ty==='checkbox'?'checkbox':ty==='radio'?'radio':ty==='range'?'slider':ty==='hidden'?null:ty==='search'?'searchbox':'textbox'}
  if(t==='select')return el.multiple?'listbox':'combobox';
  if(t==='textarea')return 'textbox';
  if(t==='option')return 'option';
  if(t==='img')return 'img';
  if(t==='ul'||t==='ol')return 'list';
  if(t==='li')return 'listitem';
  if(t==='table')return 'table';
  if(t==='tr')return 'row';
  if(t==='td')return 'cell';
  if(t==='th')return 'columnheader';
  if(t==='section'&&(el.getAttribute('aria-label')||el.getAttribute('aria-labelledby')))return 'region';
  return LAND[t]||null
}
function nameOf(el,cheap){
  var v=el.getAttribute('aria-label');if(v&&clean(v))return clean(v);
  var lb=el.getAttribute('aria-labelledby');
  if(lb){var s=clean(lb.split(/\s+/).map(function(i){var e=document.getElementById(i);return e?e.textContent:''}).join(' '));if(s)return s}
  var T=el.tagName;
  if(el.labels&&el.labels.length){var s2=clean([].map.call(el.labels,function(l){return l.textContent}).join(' '));if(s2)return s2}
  if(T==='IMG')return clean(el.alt);
  if(T==='INPUT'){var ty=(el.type||'').toLowerCase();if(/^(button|submit|reset)$/.test(ty))return clean(el.value)||ty;return clean(el.placeholder||el.title||el.name)}
  if(T==='TEXTAREA'||T==='SELECT')return clean(el.placeholder||el.title||el.name);
  return clean(cheap?el.textContent:(el.innerText||el.textContent))||clean(el.title)
}
function styleOf(el){try{return getComputedStyle(el)}catch(e){return null}}
function visible(el){
  var r=el.getBoundingClientRect();if(!(r.width>0&&r.height>0))return false;
  var cs=styleOf(el);return !cs||(cs.visibility!=='hidden'&&cs.display!=='none'&&+cs.opacity>0)
}
function hiddenSubtree(el){
  if(el.hidden||el.getAttribute('aria-hidden')==='true')return true;
  var cs=styleOf(el);return !!cs&&cs.display==='none'
}
function enabled(el){return !el.disabled&&el.getAttribute('aria-disabled')!=='true'}
function box(el){var r=el.getBoundingClientRect();return {x:Math.round(r.x),y:Math.round(r.y),w:Math.round(r.width),h:Math.round(r.height)}}
function find(o){
  o=o||{};
  if(o.selector){var l=qall(o.selector);
    try{document.querySelector(o.selector)}catch(e){throw new Error('invalid selector: '+e.message)}
    return [].slice.call(l)}
  if(!o.role&&!o.name&&!o.text)return [];
  var all=document.querySelectorAll('*'),out=[],nl=o.name?o.name.toLowerCase():null,tl=o.text?o.text.toLowerCase():null,names=new Map();
  function lname(el){var v=names.get(el);if(v===undefined){v=nameOf(el).toLowerCase();names.set(el,v)}return v}
  // The name prefilter uses textContent (no layout); innerText is read only for elements that pass it.
  function cheapHas(el){return nameOf(el,true).toLowerCase().indexOf(nl)>=0}
  for(var i=0;i<all.length;i++){var el=all[i];
    if(o.role&&roleOf(el)!==o.role)continue;
    if(nl&&(!cheapHas(el)||lname(el).indexOf(nl)<0))continue;
    // textContent is a cheap prefilter that does not force layout; innerText is read only for elements that pass it.
    if(tl&&(clean(el.textContent).toLowerCase().indexOf(tl)<0||clean(el.innerText||'').toLowerCase().indexOf(tl)<0))continue;
    out.push(el)}
  if(nl){var rank=new Map();out.forEach(function(e){rank.set(e,lname(e)===nl?0:1)});out.sort(function(a,b){return rank.get(a)-rank.get(b)})}
  return out
}
function attrs(el){
  var o={},keep=['id','class','href','src','type','name','value','placeholder','alt','title','for','action','method','role','aria-label','aria-expanded','aria-checked','aria-selected','aria-disabled','data-testid'];
  keep.forEach(function(k){var v=el.getAttribute(k);if(v!=null&&v!=='')o[k]=cut(k==='value'&&el.type==='password'?'********':v,100)});
  return o
}
function info(el){
  var o={selector:sel(el),tag:el.tagName.toLowerCase(),role:roleOf(el),name:cut(nameOf(el),80),text:cut(el.innerText||el.textContent||'',120),attrs:attrs(el),box:box(el),visible:visible(el),enabled:enabled(el)};
  if(/^(INPUT|SELECT|TEXTAREA)$/.test(el.tagName)&&el.type!=='password')o.value=cut(el.value,80);
  if(el.type==='checkbox'||el.type==='radio')o.checked=!!el.checked;
  return o
}
function query(o){
  var l=find(o),max=o.limit||10;
  return {total:l.length,matches:l.slice(0,max).map(info)}
}

// outline and accessibility tree
var SKIP={SCRIPT:1,STYLE:1,NOSCRIPT:1,TEMPLATE:1,HEAD:1,LINK:1,META:1,SVG:1};
var TEXTTAGS={P:1,LI:1,TD:1,TH:1,BLOCKQUOTE:1,FIGCAPTION:1,PRE:1,DT:1,DD:1,SUMMARY:1,LABEL:0};
var HASINT='a[href],button,input,select,textarea,[role=button],[role=link]';
function states(el,role){
  var s=[],d=document.activeElement===el;
  if(!enabled(el))s.push('disabled');
  if(role==='checkbox'||role==='radio'||role==='switch'){var c=el.checked!=null&&el.type?el.checked:el.getAttribute('aria-checked')==='true';s.push(c?'checked':'unchecked')}
  var ex=el.getAttribute('aria-expanded');if(ex)s.push(ex==='true'?'expanded':'collapsed');
  if(el.getAttribute('aria-selected')==='true'||el.selected)s.push('selected');
  if(el.getAttribute('aria-pressed')==='true')s.push('pressed');
  if(el.required||el.getAttribute('aria-required')==='true')s.push('required');
  if(el.readOnly)s.push('readonly');
  if(el.getAttribute('aria-invalid')==='true')s.push('invalid');
  if(d)s.push('focused');
  if(/^h[1-6]$/i.test(el.tagName))s.push('level='+el.tagName[1]);
  if(el.getAttribute('aria-level'))s.push('level='+el.getAttribute('aria-level'));
  return s
}
function tree(o){
  o=o||{};var maxDepth=o.maxDepth==null?8:o.maxDepth,cap=o.cap||150,withSel=o.sel!==false,ax=!!o.ax;
  var lines=[],total=0;
  function emit(depth,text){total++;if(lines.length<cap)lines.push(new Array(depth+1).join('  ')+text)}
  function line(el,role,depth){
    var box_=/^(banner|navigation|main|complementary|contentinfo|search|form|region|dialog|list|table|row|alert|status)$/.test(role);
    var name=box_?cut(el.getAttribute('aria-label')||'',60):cut(nameOf(el),ax?80:60),p=role+(name?' "'+name+'"':'');
    var x=[];
    if(role==='heading')x.push('h'+(el.tagName[1]||el.getAttribute('aria-level')||'?'));
    if(role==='link'){var h=el.getAttribute('href');if(h)x.push('-> '+cut(h,80))}
    if(/^(textbox|searchbox|combobox|checkbox|radio|slider|listbox)$/.test(role)&&el.tagName){
      if(el.type&&el.tagName==='INPUT'&&el.type!=='text')x.push('type='+el.type);
      if(el.type!=='password'&&el.value&&!/^(checkbox|radio)$/.test(el.type||''))x.push('value="'+cut(el.type==='password'?'':(el.tagName==='SELECT'&&el.selectedOptions[0]?el.selectedOptions[0].text:el.value),40)+'"')}
    if(ax){x=x.concat(states(el,role))}else{if(!enabled(el))x.push('disabled');if(el.required)x.push('required');if(el.checked)x.push('checked')}
    if(withSel&&!ax)x.push(sel(el));
    emit(depth,p+(x.length?' ['+x.join(', ')+']':''))
  }
  function walk(el,depth){
    for(var c=el.firstElementChild;c;c=c.nextElementSibling){
      if(SKIP[c.tagName.toUpperCase()]||hiddenSubtree(c))continue;
      var role=roleOf(c),land=role&&(LAND[c.tagName.toLowerCase()]||role==='region'||role==='dialog'||/^(banner|navigation|main|complementary|contentinfo|search|form|region|alert|status|dialog)$/.test(role));
      if(c.tagName==='INPUT'&&c.type==='hidden')continue;
      if(role&&(role==='link'||role==='button'||role==='heading'||/^(textbox|searchbox|combobox|checkbox|radio|slider|listbox|switch|tab|menuitem|option)$/.test(role)||(ax&&/^(img|option)$/.test(role)))){
        if(!ax&&role==='option')continue;
        if(role==='img'&&!c.alt&&!c.getAttribute('aria-label'))continue;
        line(c,role,depth);
        if(role==='combobox'||role==='listbox'||role==='img'||role==='link'||role==='button'||role==='heading')continue;
        continue
      }
      if(land){if(depth<=maxDepth){line(c,role,depth);walk(c,depth+1)}else total++;continue}
      if(ax&&role&&/^(list|table|row)$/.test(role)){line(c,role,depth);walk(c,depth+1);continue}
      if(TEXTTAGS[c.tagName]&&!c.querySelector(HASINT)){
        var tx=cut(c.innerText||c.textContent,ax?100:80);
        if(tx)emit(depth,(ax?(role||'text'):'text')+' "'+tx+'"');
        continue
      }
      walk(c,depth)
    }
  }
  if(document.body)walk(document.body,0);
  return {url:location.href,title:document.title,lines:lines,total:total,truncated:total>lines.length}
}
function flat(){return tree({sel:false,cap:400,maxDepth:12}).lines.map(function(l){return l.trim()})}

function ev(el,type,C){try{el.dispatchEvent(new C(type,{bubbles:true,cancelable:true,view:window}))}catch(e){}}
function click(o){
  var els=find(o);if(!els.length)return {ok:false,error:'no element matches',matches:0};
  var el=els.filter(visible)[0]||els[0];
  if(!visible(el))return {ok:false,error:'element is not visible',selector:sel(el),matches:els.length};
  if(!enabled(el))return {ok:false,error:'element is disabled',selector:sel(el),matches:els.length};
  try{el.scrollIntoView({block:'center',inline:'center'})}catch(e){}
  var r={ok:true,selector:sel(el),role:roleOf(el),name:cut(nameOf(el),60),matches:els.length};
  ['pointerdown','mousedown'].forEach(function(t){ev(el,t,t[0]==='p'&&window.PointerEvent?PointerEvent:MouseEvent)});
  try{el.focus()}catch(e){}
  ['pointerup','mouseup'].forEach(function(t){ev(el,t,t[0]==='p'&&window.PointerEvent?PointerEvent:MouseEvent)});
  el.click();
  return r
}
function setVal(el,v){
  var proto=Object.getPrototypeOf(el),d=proto&&Object.getOwnPropertyDescriptor(proto,'value');
  if(d&&d.set)d.set.call(el,v);else el.value=v
}
function fill(fields){
  var out=[];
  Object.keys(fields||{}).forEach(function(s){
    var v=fields[s],res={selector:s};
    var el;try{el=document.querySelector(s)}catch(e){res.ok=false;res.error='invalid selector';out.push(res);return}
    if(!el){res.ok=false;res.error='no element matches';out.push(res);return}
    try{
      var T=el.tagName,ty=(el.type||'').toLowerCase();
      if(T==='SELECT'){
        var opt=[].filter.call(el.options,function(op){return op.value===String(v)||clean(op.text)===String(v)})[0];
        if(!opt){res.ok=false;res.error='no option "'+v+'"';out.push(res);return}
        el.value=opt.value;ev(el,'input',Event);ev(el,'change',Event)
      }else if(ty==='checkbox'||ty==='radio'){
        var want=(v===true||v==='true'||v==='1'||v==='on'||v===1);
        if(ty==='radio')want=true;
        if(el.checked!==want)el.click()
      }else if(T==='INPUT'||T==='TEXTAREA'){
        try{el.focus()}catch(e){}
        setVal(el,String(v));ev(el,'input',Event);ev(el,'change',Event)
      }else if(el.isContentEditable){el.focus();el.textContent=String(v);ev(el,'input',Event)}
      else{res.ok=false;res.error='not a form control';out.push(res);return}
      res.ok=true;res.value=ty==='password'?'********':cut(ty==='checkbox'||ty==='radio'?String(el.checked):el.value,60);
      if(el.validationMessage)res.validation=el.validationMessage
    }catch(e){res.ok=false;res.error=String(e&&e.message||e)}
    out.push(res)
  });
  return out
}
function submit(target,fields){
  var el=null;
  if(typeof target==='string'){el=document.querySelector(target);if(!el)return {ok:false,error:'submit selector matches nothing'};if(el.tagName==='FORM'){}else{click({selector:target});return {ok:true,via:'click'}}}
  var form=el;
  if(!form){var k=Object.keys(fields||{});for(var i=k.length-1;i>=0&&!form;i--){var f=document.querySelector(k[i]);if(f&&f.form)form=f.form}}
  if(!form)return {ok:false,error:'no form to submit'};
  if(form.requestSubmit)form.requestSubmit();else form.submit();
  return {ok:true,via:'form'}
}
function problems(fields){
  var out=[],seen={};
  function add(sel_,msg){var k=sel_+msg;if(!seen[k]&&msg){seen[k]=1;out.push({selector:sel_,message:cut(msg,120)})}}
  Object.keys(fields||{}).forEach(function(s){var el=document.querySelector(s);if(el&&el.validationMessage)add(s,el.validationMessage);
    if(el&&el.form)[].forEach.call(el.form.elements,function(e){if(e.validationMessage)add(sel(e),e.validationMessage)})});
  [].forEach.call(document.querySelectorAll('[role=alert],[aria-live=assertive],.error,.invalid-feedback,.field-error,[aria-invalid=true]'),function(e){
    if(!visible(e))return;var t=cut(e.innerText||'',120);if(t)add(sel(e),t)});
  return out.slice(0,10)
}
function settle(ms){
  var start=now();ms=ms||1500;
  return new Promise(function(res){(function tick(){
    var q=now();
    if(pending===0&&q-lastNet>=150&&q-lastMut>=150||q-start>=ms)res({elapsed_ms:q-start,idle:pending===0});
    else setTimeout(tick,50)})()})
}
function waitFor(o,timeout){
  var start=now();timeout=timeout||5000;
  function met(){
    if(o.selector){var e;try{e=document.querySelector(o.selector)}catch(x){throw new Error('invalid selector')}return !!e&&visible(e)}
    if(o.text)return (document.body?document.body.innerText:'').indexOf(o.text)>=0;
    if(o.network_idle)return pending===0&&now()-lastNet>=500&&now()-lastMut>=300;
    return true
  }
  return new Promise(function(res,rej){(function tick(){
    var ok;try{ok=met()}catch(e){return rej(e)}
    if(ok)res({met:true,elapsed_ms:now()-start});
    else if(now()-start>=timeout)res({met:false,elapsed_ms:now()-start});
    else setTimeout(tick,50)})()})
}
function logs(since,filter){
  var out=LOG.filter(function(e){
    if(since&&e.t<=since)return false;
    if(e.type==='net'){if(!(e.status===0||e.status>=400||e.ms>=1000||e.err))return false}
    return true});
  if(filter){var f=String(filter).toLowerCase();
    var types={errors:/^(error|unhandledrejection|resource|console\.error)$/,console:/^console\./,network:/^(net|resource)$/,failed:/^(net|resource)$/,slow:/^net$/,warnings:/^console\.warn$/};
    if(types[f]){out=out.filter(function(e){return types[f].test(e.type)&&(f!=='failed'||e.type==='resource'||e.status===0||e.status>=400||e.err)&&(f!=='slow'||e.ms>=1000)})}
    else out=out.filter(function(e){return JSON.stringify(e).toLowerCase().indexOf(f)>=0})}
  return {now:now(),total:out.length,entries:out.slice(-100),truncated:out.length>100}
}
function check(c){
  var r={check:c};
  try{
    var bt=document.body?document.body.innerText:'';
    if(c.url_matches!=null){var u=location.href;r.actual=u;try{r.pass=new RegExp(c.url_matches).test(u)}catch(e){r.pass=u.indexOf(c.url_matches)>=0}return r}
    if(c.url_contains!=null){r.actual=location.href;r.pass=location.href.indexOf(c.url_contains)>=0;return r}
    if(c.title_contains!=null){r.actual=document.title;r.pass=document.title.toLowerCase().indexOf(String(c.title_contains).toLowerCase())>=0;return r}
    if(c.page_text_contains!=null){r.pass=bt.indexOf(c.page_text_contains)>=0;r.actual=r.pass?'found':'not found; page text starts: '+cut(bt,80);return r}
    if(c.page_text_absent!=null){r.pass=bt.indexOf(c.page_text_absent)<0;r.actual=r.pass?'absent':'present';return r}
    if(c.selector||c.role||c.name){
      var els=find(c),n=els.length,el=els.filter(visible)[0]||els[0];
      if(c.count!=null){r.actual=n;r.pass=n===c.count;return r}
      if(c.exists===false){r.actual=n?'exists ('+n+')':'absent';r.pass=!n;return r}
      if(!el){r.actual='no element matches';r.pass=false;return r}
      var ok=true,act={};
      if(c.visible!=null){act.visible=visible(el);ok=ok&&act.visible===c.visible}
      if(c.enabled!=null){act.enabled=enabled(el);ok=ok&&act.enabled===c.enabled}
      if(c.checked!=null){act.checked=!!el.checked;ok=ok&&act.checked===c.checked}
      if(c.text_contains!=null){act.text=cut(el.innerText||el.textContent||el.value||'',160);ok=ok&&String(el.innerText||el.textContent||el.value||'').indexOf(c.text_contains)>=0}
      if(c.text_equals!=null){act.text=cut(el.innerText||el.textContent||'',160);ok=ok&&clean(el.innerText||el.textContent||'')===clean(c.text_equals)}
      if(c.value!=null){act.value=el.type==='password'?'********':cut(el.value,80);ok=ok&&String(el.value)===String(c.value)}
      if(c.attr){Object.keys(c.attr).forEach(function(k){act['attr:'+k]=el.getAttribute(k);ok=ok&&el.getAttribute(k)===c.attr[k]})}
      if(!Object.keys(act).length){act.exists=true}
      r.actual=act;r.pass=ok;return r
    }
    r.pass=false;r.actual='unknown check: give selector, url_matches, url_contains, title_contains, page_text_contains or page_text_absent'
  }catch(e){r.pass=false;r.actual='error: '+String(e&&e.message||e)}
  return r
}

function editable(el){return el&&(/^(INPUT|TEXTAREA)$/.test(el.tagName)||el.isContentEditable)}
function key(keys){
  var out=[];
  String(keys).split(/\s+/).filter(Boolean).slice(0,60).forEach(function(tok){
    var parts=tok.length>1?tok.split('+'):[tok],k=parts.pop()||'+';
    var init={key:k,bubbles:true,cancelable:true,shiftKey:parts.indexOf('Shift')>=0,ctrlKey:parts.indexOf('Control')>=0,altKey:parts.indexOf('Alt')>=0,metaKey:parts.indexOf('Meta')>=0};
    var el=document.activeElement||document.body;
    var go=el.dispatchEvent(new KeyboardEvent('keydown',init));
    if(go){
      if(k.length===1&&!init.ctrlKey&&!init.metaKey&&editable(el)){
        if(el.isContentEditable)document.execCommand('insertText',false,k);
        else{setVal(el,el.value+k);ev(el,'input',Event)}
      }else if(k==='Backspace'&&editable(el)&&!el.isContentEditable){setVal(el,el.value.slice(0,-1));ev(el,'input',Event)}
      else if(k==='Enter'){
        if(el.tagName==='TEXTAREA'){setVal(el,el.value+'\n');ev(el,'input',Event)}
        else if(el.tagName==='INPUT'&&el.form&&!/^(button|submit|reset|checkbox|radio)$/.test(el.type)){if(el.form.requestSubmit)el.form.requestSubmit()}
        else if(/^(BUTTON|A|INPUT|SUMMARY)$/.test(el.tagName))el.click()}
      else if(k===' '&&/^(BUTTON|INPUT|SUMMARY)$/.test(el.tagName)&&!editable(el))el.click();
      else if(k==='Tab'){
        var f=[].filter.call(document.querySelectorAll('a[href],button,input,select,textarea,[tabindex]'),function(e){return !e.disabled&&e.tabIndex>=0&&visible(e)});
        var i=f.indexOf(el),n=f[(i+(init.shiftKey?-1:1)+f.length)%f.length];if(n)n.focus()}
    }
    el.dispatchEvent(new KeyboardEvent('keyup',init));
    out.push({key:tok,target:sel(document.activeElement||el)})
  });
  return out
}
function storage(o){
  o=o||{};var r={url:location.href,origin:location.origin};
  function dump(st){var d={},n=0,t=0;try{t=st.length;for(var i=0;i<st.length&&n<50;i++){var k=st.key(i);if(o.key&&k.indexOf(o.key)<0)continue;d[k]=cut(st.getItem(k),200);n++}}catch(e){return {error:String(e.message||e)}}return {total:t,items:d}}
  r.localStorage=dump(window.localStorage);r.sessionStorage=dump(window.sessionStorage);
  var c={};document.cookie.split(';').forEach(function(p){var i=p.indexOf('=');if(i<0)return;var k=p.slice(0,i).trim();if(k&&(!o.key||k.indexOf(o.key)>=0))c[k]=cut(p.slice(i+1),120)});
  r.cookies=c;r.note='cookies are only those visible to JS (not HttpOnly)';
  return r
}
function pageText(sel_,max){
  var el=sel_?document.querySelector(sel_):document.body;
  if(!el)return {ok:false,error:'no element matches'};
  var t=String(el.innerText||el.textContent||'').replace(/\n{3,}/g,'\n\n').trim();
  return {ok:true,chars:t.length,truncated:t.length>max,text:t.slice(0,max)}
}
window.__fb={
  key:key,storage:storage,pageText:pageText,
  version:1,find:find,query:query,sel:sel,info:info,tree:tree,flat:flat,click:click,fill:fill,submit:submit,problems:problems,
  settle:settle,waitFor:waitFor,logs:logs,check:check,
  status:function(){return {url:location.href,title:document.title,ready:document.readyState,pending:pending}}
};
})();
"""#
}
