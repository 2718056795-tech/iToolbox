// Served only to the peer browser. PIN and files never enter URLs, cookies or localStorage.
let drivePortal = #"""
<!doctype html>
<html lang="zh-CN">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>无线 U 盘 · iToolbox</title>
<style>
:root { color-scheme: light dark; font: 100% -apple-system, BlinkMacSystemFont, "Segoe UI", system-ui, sans-serif;
 --base:#f2f4f5; --text:#151b1e; --surface:#fff; --line:#d5dbde; --secondary:#506061;
 --action:#09694f; --accent:#9deaca; --ink:#073d30; --tinted:#eaf8f3; background:var(--base); color:var(--text) }
body { max-width:34rem; margin:clamp(1rem,5vh,3.5rem) auto; padding:0 1rem max(1rem,env(safe-area-inset-bottom)) }
section,form { border-radius:1.4rem; padding:1.25rem; margin:1rem 0; border:1px solid var(--line); background:var(--surface) }
h1,h2,p { margin:.4rem 0 .8rem }
h1 { font-size:2rem; letter-spacing:-.025em }
h2 { font-size:1.15rem }
p,small { color:var(--secondary); line-height:1.55; overflow-wrap:anywhere }
main>small { font-weight:650; color:var(--action) }
button,input { box-sizing:border-box; font:inherit; width:100%; min-height:44px; margin:.4rem 0; border-radius:.9rem; padding:.8rem }
input { border:1px solid var(--line); background:var(--base); color:var(--text) }
#pin { font-size:1.5rem; text-align:center; letter-spacing:.32em; padding-inline:.2rem }
button { border:0; cursor:pointer; font-weight:600; background:var(--accent); color:var(--ink); overflow-wrap:anywhere }
button:disabled { opacity:.6; cursor:wait }
button:focus-visible,input:focus-visible { outline:3px solid var(--action); outline-offset:3px }
button:active:enabled { filter:brightness(.93) }
#files button,#leave { text-align:left; background:var(--tinted); color:var(--action) }
#files button { display:flex; align-items:baseline; gap:.7rem; justify-content:space-between }
#files small { flex-shrink:0; font-weight:400; font-variant-numeric:tabular-nums }
#leave { text-align:center }
#result:not(:empty) { position:sticky; bottom:.75rem; padding:.85rem 1rem; border-radius:1rem; border:1px solid var(--line);
 background:var(--surface); color:var(--text); box-shadow:0 3px 10px #0001 }
#selection { display:block; font-variant-numeric:tabular-nums }
@media(prefers-color-scheme:dark) {
 :root { --base:#0f1013; --text:#f5f5f7; --surface:#202126; --line:#383a41; --secondary:#b2b6bf;
 --action:#91e4c4; --accent:#86e1bb; --ink:#092f24; --tinted:#19382e }
}
</style>
<main>
<small>iToolbox</small>
<h1>无线 U 盘</h1>
<p>请保持 iPhone 的传输页面打开。HTTP 传输未加密，仅在可信的局域网内使用。</p>
<form id="login" autocomplete="off">
<label>手机上的 8 位访问码
<input required id="pin" type="password" inputmode="numeric" pattern="[0-9]{8}" maxlength="8" autocomplete="off">
</label>
<button>连接 iPhone</button>
</form>
<div id="transfer" hidden>
<section>
<h2>从 iPhone 下载</h2>
<div id="files"></div>
</section>
<section>
<h2>发送到 iPhone</h2>
<small>单个文件最多 64 MiB，每次会话最多 32 个、共 256 MiB。发送后，请在手机端手动保存。</small>
<input type="file" multiple id="picker" aria-label="选择文件">
<small id="selection" aria-live="polite"></small>
<button id="upload">发送所选文件</button>
</section>
<button id="leave">断开连接</button>
</div>
<p role="status" aria-atomic="true" id="result"></p>
</main>
<script>
'use strict';
const el = id => document.getElementById(id);
let code = '';
let delivered = 0;
function fileSize(bytes) {
 const unit = bytes >= 1048576 ? 1048576 : bytes >= 1024 ? 1024 : 1;
 return (bytes / unit).toLocaleString('zh-CN', {maximumFractionDigits:1}) +
   (unit === 1 ? ' B' : unit === 1024 ? ' KiB' : ' MiB');
}
function resetSelection() {
 delivered = 0; el('picker').value = ''; el('selection').textContent = '';
}
el('picker').onchange = () => {
 delivered = 0;
 const files = Array.from(el('picker').files);
 el('selection').textContent = files.length ? '已选 ' + files.length + ' 个文件 · ' +
   fileSize(files.reduce((sum, file) => sum + file.size, 0)) : '';
 say('');
};
function say(text) { el('result').textContent = text; }
function logout() {
 code = ''; resetSelection(); el('pin').value = '';
 el('files').replaceChildren(); el('login').hidden = false; el('transfer').hidden = true;
 say('');
}
async function request(path, options = {}) {
 const headers = new Headers(options.headers);
 headers.set('X-Drive-Pin', code);
 const response = await fetch(path, { ...options, headers, credentials:'omit', cache:'no-store', redirect:'error' });
 if (response.status === 403) {
   logout(); throw Error('访问码有误，请核对手机页面。多次输错将停止会话。');
 }
 if (response.status === 413) throw Error('超出文件大小或会话限额，请缩小文件或重新开启会话。');
 if (!response.ok) throw Error('请求失败，请检查文件名、文件大小及手机剩余空间。');
 return response;
}
async function run(action) {
 document.querySelectorAll('button,input').forEach(node => node.disabled = true);
 say('正在传输…');
 try { await action(); }
 catch (error) { say(error instanceof TypeError ? '无法连接，请检查网络和手机会话。' : error.message); }
 finally { document.querySelectorAll('button,input').forEach(node => node.disabled = false); }
}
async function download(file) {
 const response = await request('/files/' + file.id);
 const data = await response.blob();
 if (response.status !== 200 || data.size !== file.size) throw Error('文件接收不完整，请重新下载。');
 const link = document.createElement('a');
 link.href = URL.createObjectURL(data);
 link.download = file.name; document.body.append(link); link.click(); link.remove();
 setTimeout(() => URL.revokeObjectURL(link.href), 30000);
 say('文件已传至浏览器，请查看下载列表。');
}
el('login').onsubmit = event => {
 event.preventDefault();
 run(async () => {
   code = el('pin').value;
   const list = await (await request('/files')).json();
   el('files').replaceChildren();
   if (!list.length) el('files').textContent = '手机没有选定可下载的文件。';
   for (const file of list) {
     const button = document.createElement('button');
     const title = document.createElement('span');
     title.dir = 'auto'; title.textContent = '↓ ' + file.name;
     const size = document.createElement('small');
     size.textContent = fileSize(file.size);
     button.append(title, size);
     button.setAttribute('aria-label', '下载 ' + file.name + ' · ' + size.textContent);
     button.onclick = () => run(() => download(file));
     el('files').append(button);
   }
   el('pin').value = ''; el('login').hidden = true; el('transfer').hidden = false;
   say(list.length ? '已连接 · 可下载 ' + list.length + ' 个文件' : '已连接 · iPhone 只接收文件');
 });
};
el('upload').onclick = () => run(async () => {
 const files = Array.from(el('picker').files);
 if (!files.length) return say('请先选择文件。');
 const tooLarge = files.find(file => file.size > 64 * 1024 * 1024);
 if (tooLarge) throw Error('文件超过 64 MiB，无法发送：' + tooLarge.name);
 if (files.length > 32 || files.reduce((total, file) => total + file.size, 0) > 256 * 1024 * 1024)
   throw Error('选择的文件超过会话限额，请减少文件数量或大小。');
 while (delivered < files.length) {
   const file = files[delivered];
   say('正在发送 ' + (delivered + 1) + ' / ' + files.length + ' · ' + file.name);
   try {
     const response = await request('/inbox', { method:'PUT', body:file, headers:{
         'Content-Type':'application/octet-stream', 'X-File-Name': encodeURIComponent(file.name)
     }});
     if (response.status !== 201) throw Error('手机尚未确认接收。');
     delivered++;
   } catch (error) {
     if (!code) throw error;
     const reason = error instanceof TypeError ? '连接中断，请先核对手机已收文件。' : error.message;
     return say('已确认 ' + delivered + ' / ' + files.length + '。' + file.name + ' 发送未确认。' + reason);
   }
 }
 resetSelection(); say('已发送 ' + files.length + ' 个文件，请在 iPhone 上保存。');
});
el('leave').onclick = () => { logout(); say('已断开。请在手机上停止会话。'); };
window.addEventListener('pagehide', logout);
</script>
</html>
"""#
