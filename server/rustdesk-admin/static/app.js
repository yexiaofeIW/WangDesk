/* RustDesk OSS 管理台前端 —— 无第三方依赖 */
'use strict';

const S = {
  token: localStorage.getItem('rda_token') || '',
  user: null,
  tab: 'overview',
  clientPlatform: 'windows',
  devices: [], groups: [], strategies: [], options: [],
  devicesNow: 0, onlineWindow: 50,
};

const app = document.getElementById('app');
const $ = (sel, el = document) => el.querySelector(sel);
const $$ = (sel, el = document) => Array.from(el.querySelectorAll(sel));

const NAV = [
  ['overview', '概览'],
  ['devices', '设备台账'],
  ['groups', '设备分组'],
  ['strategies', '集中配置'],
  ['audit', '审计日志'],
  ['users', '账号管理'],
  ['invites', '邀请码'],
  ['books', '共享地址簿'],
  ['download', '客户端下载'],
];

const ACTION_LABELS = {
  login: '登录', logout: '登出', login_failed: '登录失败',
  device_online: '设备首次上线',
  device_rename: '设备改 ID',
  connect_request: '远程连接请求',
  session_active: '检测到活动连接', session_end: '活动连接结束',
  device_update: '修改设备台账',
  group_create: '新建分组', group_update: '修改分组', group_delete: '删除分组',
  strategy_create: '新建配置策略', strategy_update: '修改配置策略', strategy_delete: '删除配置策略',
  user_create: '新建账号', user_update: '修改账号', user_disable: '禁用账号',
  client_register: '客户端邀请注册', client_device_bind: '客户端绑定设备',
  client_device_rebind: '客户端换绑设备',
  invite_create: '新建邀请码', invite_update: '修改邀请码',
  ab_peer_add: '地址簿添加设备', ab_peer_update: '地址簿修改设备', ab_peer_delete: '地址簿删除设备',
  audit_note: '会话备注',
  client_package_upload: '更新客户端安装包',
  client_package_delete: '删除客户端安装包',
};

function esc(v) {
  return String(v ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
}

function toast(msg, bad = false) {
  const el = document.createElement('div');
  el.className = 'toast' + (bad ? ' err' : '');
  el.textContent = msg;
  document.body.appendChild(el);
  setTimeout(() => el.remove(), 3200);
}

async function copyText(text) {
  if (window.isSecureContext && navigator.clipboard && navigator.clipboard.writeText) {
    try {
      await navigator.clipboard.writeText(text);
      return true;
    } catch (_) {}
  }
  const input = document.createElement('textarea');
  input.value = text;
  input.setAttribute('readonly', '');
  input.style.position = 'fixed';
  input.style.left = '-9999px';
  document.body.appendChild(input);
  input.focus();
  input.select();
  input.setSelectionRange(0, input.value.length);
  let ok = false;
  try { ok = document.execCommand('copy'); } catch (_) {}
  input.remove();
  return ok;
}

function fmtTime(ts) {
  if (!ts) return '—';
  const d = new Date(ts * 1000);
  return d.toLocaleString('zh-CN', { hour12: false, year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', second: '2-digit' });
}

function fmtAgo(sec) {
  if (sec == null) return '—';
  if (sec < 10) return '刚刚';
  if (sec < 60) return sec + ' 秒前';
  if (sec < 3600) return Math.floor(sec / 60) + ' 分钟前';
  if (sec < 86400) return Math.floor(sec / 3600) + ' 小时前';
  return Math.floor(sec / 86400) + ' 天前';
}

async function api(path, opts = {}) {
  const { method = 'GET', body } = opts;
  const headers = {};
  if (S.token) headers['Authorization'] = 'Bearer ' + S.token;
  const init = { method, headers };
  if (body !== undefined) {
    headers['Content-Type'] = 'application/json';
    init.body = JSON.stringify(body);
  }
  const r = await fetch(path, init);
  const txt = await r.text();
  let data = null;
  try { data = txt ? JSON.parse(txt) : null; } catch (e) { data = txt; }
  if (r.status === 401) {
    clearLogin();
    renderLogin();
    throw new Error('登录已过期，请重新登录');
  }
  if (!r.ok) throw new Error((data && data.error) ? data.error : ('请求失败 HTTP ' + r.status));
  return data;
}

function clearLogin() {
  S.token = '';
  S.user = null;
  localStorage.removeItem('rda_token');
}

/* ------------------------------ 登录 ------------------------------ */
function renderLogin(message = '') {
  app.innerHTML = `
    <div class="loginbox">
      <h1>RustDesk 管理台</h1>
      <div class="sub">公司自建 RustDesk 服务器 · 运维管理</div>
      <form id="login-form">
        <label class="fld"><span>用户名</span><input id="login-user" type="text" autocomplete="username" placeholder="管理员账号"></label>
        <label class="fld"><span>密码</span><input id="login-pass" type="password" autocomplete="current-password" placeholder="密码"></label>
        <div class="err" id="login-err">${esc(message)}</div>
        <button class="btn primary" type="submit" id="login-btn">登录</button>
      </form>
      <div class="small muted" style="margin-top:16px">仅管理员可进入管理台。普通账号请在 RustDesk 客户端「账户」中登录。</div>
    </div>`;
  $('#login-form').addEventListener('submit', async (ev) => {
    ev.preventDefault();
    const btn = $('#login-btn');
    btn.disabled = true;
    $('#login-err').textContent = '';
    try {
      const data = await api('/api/login', { method: 'POST', body: { username: $('#login-user').value.trim(), password: $('#login-pass').value, type: 'account' } });
      if (!data || !data.access_token) throw new Error('登录失败');
      if (!data.user || !data.user.is_admin) {
        try { await fetch('/api/logout', { method: 'POST', headers: { 'Authorization': 'Bearer ' + data.access_token } }); } catch (e) {}
        throw new Error('该账号不是管理员，不能进入管理台');
      }
      S.token = data.access_token;
      S.user = data.user;
      localStorage.setItem('rda_token', S.token);
      renderShell();
    } catch (e) {
      $('#login-err').textContent = e.message || String(e);
    } finally { btn.disabled = false; }
  });
}

/* ------------------------------ 外壳 ------------------------------ */
function renderShell() {
  app.innerHTML = `
    <header class="topbar">
      <span class="brand">RustDesk 管理台</span>
      <span class="ver">自建服务器 · 192.168.5.47</span>
      <span class="spacer"></span>
      <span class="who">${esc(S.user ? (S.user.display_name || S.user.name) : '')}（管理员）</span>
      <button id="logout-btn">退出登录</button>
    </header>
    <div class="layout">
      <aside class="side" id="side">
        ${NAV.map(([k, n]) => `<button class="item" data-tab="${k}">${n}</button>`).join('')}
      </aside>
      <main class="main" id="main"></main>
    </div>`;
  $('#logout-btn').addEventListener('click', async () => {
    try { await api('/api/logout', { method: 'POST' }); } catch (e) {}
    clearLogin();
    renderLogin();
  });
  $$('#side .item').forEach(b => b.addEventListener('click', () => switchTab(b.dataset.tab)));
  switchTab(S.tab);
}

function setActive() {
  $$('#side .item').forEach(b => b.classList.toggle('active', b.dataset.tab === S.tab));
}

async function switchTab(tab) {
  S.tab = tab;
  setActive();
  const main = $('#main');
  if (!main) return;
  main.innerHTML = '<div class="empty">加载中…</div>';
  try {
    if (tab === 'overview') await loadOverview();
    else if (tab === 'devices') await loadDevices();
    else if (tab === 'groups') await loadGroups();
    else if (tab === 'strategies') await loadStrategies();
    else if (tab === 'audit') await loadAudit();
    else if (tab === 'users') await loadUsers();
    else if (tab === 'invites') await loadInvites();
    else if (tab === 'books') await loadBooks();
    else if (tab === 'download') await loadClientDownload();
  } catch (e) {
    if (S.token) main.innerHTML = `<div class="card"><div class="empty">加载失败：${esc(e.message || e)}</div></div>`;
  }
}

/* ------------------------------ 通用弹窗 ------------------------------ */
function openModal(title, html, onSave, saveLabel = '保存') {
  $$('.backdrop').forEach(el => el.remove());
  const wrap = document.createElement('div');
  wrap.className = 'backdrop';
  wrap.innerHTML = `<div class="modal">
      <div class="mhead"><h3>${esc(title)}</h3><button class="x" data-close title="关闭">×</button></div>
      <div class="mbody">${html}</div>
      <div class="mfoot"><button class="btn" data-close>取消</button><button class="btn primary" id="modal-save">${esc(saveLabel)}</button></div>
    </div>`;
  document.body.appendChild(wrap);
  wrap.addEventListener('click', ev => {
    if (ev.target === wrap || ev.target.closest('[data-close]')) wrap.remove();
  });
  const saveBtn = $('#modal-save', wrap);
  if (onSave) {
    saveBtn.addEventListener('click', async () => {
      saveBtn.disabled = true;
      try { await onSave(wrap); wrap.remove(); }
      catch (e) { toast(e.message || String(e), true); }
      finally { saveBtn.disabled = false; }
    });
  } else saveBtn.remove();
  const first = wrap.querySelector('input,select,textarea');
  if (first) first.focus();
  return wrap;
}

/* ------------------------------ 概览 ------------------------------ */
async function loadOverview() {
  const d = await api('/api/admin/summary');
  S.onlineWindow = d.online_window || 50;
  const cards = [
    ['设备总数', d.devices], ['当前在线', d.online], ['设备分组', d.groups],
    ['配置策略', d.strategies], ['账号数', d.users],
  ];
  $('#main').innerHTML = `
    <div class="pagehead"><h2>概览</h2><span class="note">实时数据来自客户端心跳（最近 ${S.onlineWindow} 秒内有心跳算在线）</span></div>
    <div class="cards">${cards.map(([l, n]) => `<div class="stat"><div class="num">${esc(n)}</div><div class="lbl">${l}</div></div>`).join('')}</div>
    <div class="card"><h3 style="font-size:15px;margin-bottom:10px">最近操作</h3>${auditTable(d.recent_audit || [], true)}</div>
    <div class="hint">客户端「账户」登录与共享地址簿已接入本管理台的 /api 接口：账号在「账号管理」里创建；共享地址簿自动包含已登录的设备。</div>`;
}

function auditTable(rows, compact = false) {
  if (!rows || !rows.length) return '<div class="empty">暂无记录</div>';
  return `<div class="tablewrap"><table><thead><tr><th>时间</th><th>操作人</th><th>动作</th><th>对象</th>${compact ? '' : '<th>详情</th><th>IP</th>'}</tr></thead><tbody>${
    rows.map(r => `<tr><td class="small muted">${esc(fmtTime(r.ts))}</td><td>${esc(r.actor)}</td><td>${esc(ACTION_LABELS[r.action] || r.action)}</td><td class="mono">${esc(r.target)}</td>${compact ? '' : `<td class="small">${esc(r.detail)}</td><td class="small muted">${esc(r.ip)}</td>`}</tr>`).join('')
  }</tbody></table></div>`;
}

/* ------------------------------ 设备台账 ------------------------------ */
async function loadDevices() {
  const [d, g, st] = await Promise.all([api('/api/admin/devices'), api('/api/admin/groups'), api('/api/admin/strategies')]);
  S.devices = d.devices || [];
  S.devicesNow = d.now || Math.floor(Date.now() / 1000);
  S.onlineWindow = d.online_window || 50;
  S.groups = g.groups || [];
  S.strategies = st.strategies || [];
  const groupsById = Object.fromEntries(S.groups.map(x => [x.id, x]));
  const strategiesById = Object.fromEntries(S.strategies.map(x => [x.id, x]));
  const rows = S.devices.map(dev => {
    const s = dev.strategy_id ? strategiesById[dev.strategy_id] : null;
    return `<tr data-id="${esc(dev.id)}">
      <td><span class="dot ${dev.online ? 'on' : 'off'}"></span><span class="small">${dev.online ? '在线' : '离线'}</span></td>
      <td class="mono">${esc(dev.id)}</td>
      <td><div>${esc(dev.alias || dev.hostname || '—')}</div><div class="small muted">${esc(dev.hostname || '')}</div></td>
      <td><div>${esc(dev.owner || '—')}</div><div class="small muted">${esc(dev.department || '')}</div></td>
      <td>${esc(dev.group_name || '—')}</td>
      <td>${s ? `<span class="badge blue">${esc(s.name)}</span>` : '<span class="muted">—</span>'}</td>
      <td class="small"><div>${esc(dev.os || '—')}</div><div class="muted">v${esc(dev.version || '?')}</div></td>
      <td class="small" title="${esc(fmtTime(dev.last_seen))}">${esc(fmtAgo(dev.last_seen_ago))}</td>
      <td class="small clip" title="${esc(dev.note || '')}">${esc(dev.note || '')}</td>
      <td><button class="btn small" data-edit-device="${esc(dev.id)}">编辑</button></td>
    </tr>`;
  }).join('');
  $('#main').innerHTML = `
    <div class="pagehead">
      <h2>设备台账</h2>
      <span class="note">在线 = ${S.onlineWindow} 秒内有心跳；点「编辑」填使用人、部门、分组、备注</span>
      <span class="grow"></span>
      <input type="search" id="dev-search" placeholder="搜索 ID / 主机名 / 使用人…" style="max-width:220px">
      <button class="btn" id="dev-refresh">刷新</button>
    </div>
    <div class="card">
      ${S.devices.length ? `<div class="tablewrap"><table id="dev-table"><thead><tr>
        <th>状态</th><th>ID</th><th>主机名 / 别名</th><th>使用人 / 部门</th><th>分组</th><th>下发策略</th>
        <th>系统 / 版本</th><th>最后心跳</th><th>备注</th><th>操作</th></tr></thead><tbody>${rows}</tbody></table></div>`
        : '<div class="empty">还没有设备上报心跳。请确认客户端「ID 服务器」已配置并在线、且 API 端口 21114 可达。</div>'}
    </div>
    <div class="hint">修改设备 ID：在客户端的「设置 → 安全 → 更改 ID」里操作（已为开源版 hbbs 补上改 ID 支持，改完会发往服务器校验）。</div>`;
  $$('[data-edit-device]').forEach(b => b.addEventListener('click', () => openDeviceEdit(b.dataset.editDevice)));
  $('#dev-refresh').addEventListener('click', () => switchTab('devices'));
  $('#dev-search').addEventListener('input', (ev) => {
    const q = ev.target.value.trim().toLowerCase();
    $$('#dev-table tbody tr').forEach(tr => {
      tr.style.display = (!q || tr.textContent.toLowerCase().includes(q)) ? '' : 'none';
    });
  });
}

function openDeviceEdit(id) {
  const d = S.devices.find(x => x.id === id);
  if (!d) return;
  const opt = (list, cur) => '<option value="">— 不设置 —</option>' + list.map(g => `<option value="${g.id}" ${cur === g.id ? 'selected' : ''}>${esc(g.name)}</option>`).join('');
  const html = `
    <div class="hint">设备 ID：<span class="mono">${esc(d.id)}</span>　${dev_online_text(d)}　最后心跳：${esc(fmtAgo(d.last_seen_ago))}</div>
    <div class="grid2">
      <label class="fld"><span>别名</span><input type="text" id="ed-alias" value="${esc(d.alias || '')}"></label>
<label class="fld"><span>使用人（登录用户名）</span><input type="text" id="ed-owner" value="${esc(d.owner || '')}"></label>
      <label class="fld"><span>部门</span><input type="text" id="ed-department" value="${esc(d.department || '')}"></label>
      <label class="fld"><span>位置</span><input type="text" id="ed-location" value="${esc(d.location || '')}"></label>
      <label class="fld"><span>设备分组</span><select id="ed-group">${opt(S.groups, d.group_id)}</select></label>
      <label class="fld"><span>下发策略</span><select id="ed-strategy">${opt(S.strategies, d.strategy_id)}</select></label>
    </div>
    <label class="fld"><span>备注</span><textarea id="ed-note" style="min-height:70px">${esc(d.note || '')}</textarea></label>
    <div class="small muted">主机名：${esc(d.hostname || '—')}　系统：${esc(d.os || '—')}　版本：${esc(d.version || '—')}　IP：${esc(d.last_ip || '—')}</div>`;
  openModal('编辑设备', html, async (w) => {
    const body = {
      alias: $('#ed-alias', w).value.trim(), owner: $('#ed-owner', w).value.trim(),
      department: $('#ed-department', w).value.trim(), location: $('#ed-location', w).value.trim(),
      note: $('#ed-note', w).value, group_id: $('#ed-group', w).value || null,
      strategy_id: $('#ed-strategy', w).value || null,
    };
    await api('/api/admin/devices/' + encodeURIComponent(id), { method: 'PATCH', body });
    toast('已保存');
    await switchTab('devices');
  });
}
function dev_online_text(d) { return d.online ? '<span class="badge green">在线</span>' : '<span class="badge">离线</span>'; }

/* ------------------------------ 分组 ------------------------------ */
async function loadGroups() {
  const [g, st] = await Promise.all([api('/api/admin/groups'), api('/api/admin/strategies')]);
  S.groups = g.groups || [];
  S.strategies = st.strategies || [];
  const strategiesById = Object.fromEntries(S.strategies.map(x => [x.id, x]));
  const rows = S.groups.map(x => `<tr>
      <td><strong>${esc(x.name)}</strong></td>
      <td>${esc(x.note || '')}</td>
      <td>${esc(x.device_count ?? 0)} 台</td>
      <td>${x.strategy_id && strategiesById[x.strategy_id] ? `<span class="badge blue">${esc(strategiesById[x.strategy_id].name)}</span>` : '<span class="muted">—</span>'}</td>
      <td><button class="btn small" data-rename-group="${x.id}">重命名</button>
          <button class="btn small danger" data-del-group="${x.id}">删除</button></td>
    </tr>`).join('');
  $('#main').innerHTML = `
    <div class="pagehead"><h2>设备分组</h2><span class="note">在设备台账里把设备分配到分组</span><span class="grow"></span>
      <button class="btn primary" id="new-group">＋ 新建分组</button></div>
    <div class="card">${S.groups.length ? `<table><thead><tr><th>分组名</th><th>备注</th><th>设备数</th><th>组策略</th><th>操作</th></tr></thead><tbody>${rows}</tbody></table>` : '<div class="empty">还没有分组</div>'}</div>`;
  $('#new-group').addEventListener('click', async () => {
    const name = prompt('新分组名称');
    if (!name || !name.trim()) return;
    try { await api('/api/admin/groups', { method: 'POST', body: { name: name.trim() } }); toast('分组已创建'); await switchTab('groups'); }
    catch (e) { toast(e.message, true); }
  });
  $$('[data-rename-group]').forEach(b => b.addEventListener('click', async () => {
    const g0 = S.groups.find(x => String(x.id) === b.dataset.renameGroup);
    if (!g0) return;
    const name = prompt('重命名分组', g0.name);
    if (!name || !name.trim()) return;
    try { await api('/api/admin/groups/' + g0.id, { method: 'PATCH', body: { name: name.trim() } }); toast('已修改'); await switchTab('groups'); }
    catch (e) { toast(e.message, true); }
  }));
  $$('[data-del-group]').forEach(b => b.addEventListener('click', async () => {
    const g0 = S.groups.find(x => String(x.id) === b.dataset.delGroup);
    if (!g0) return;
    if (!confirm('确定删除分组「' + g0.name + '」？组内设备会变为未分组。')) return;
    try { await api('/api/admin/groups/' + g0.id, { method: 'DELETE' }); toast('已删除'); await switchTab('groups'); }
    catch (e) { toast(e.message, true); }
  }));
}

/* ------------------------------ 集中配置 ------------------------------ */
async function loadStrategies() {
  const [s, o] = await Promise.all([api('/api/admin/strategies'), api('/api/admin/options')]);
  S.strategies = s.strategies || [];
  S.options = o.common_options || [];
  const rows = S.strategies.map(x => `<tr>
      <td><strong>${esc(x.name)}</strong> ${x.is_default ? '<span class="badge green">默认</span>' : ''}<div class="small muted">${esc(x.description || '')}</div></td>
      <td><pre class="code" style="margin:0;max-width:420px">${esc(JSON.stringify(x.config_options || {}, null, 2))}</pre></td>
      <td class="small muted">${esc(fmtTime(x.updated_at))}</td>
      <td><button class="btn small" data-edit-strategy="${x.id}">编辑</button> <button class="btn small danger" data-del-strategy="${x.id}">删除</button></td>
    </tr>`).join('');
  $('#main').innerHTML = `
    <div class="pagehead"><h2>集中配置（策略）</h2><span class="note">客户端每 15 秒左右发一次心跳，响应里带回策略并自动应用</span><span class="grow"></span>
      <button class="btn primary" id="new-strategy">＋ 新建策略</button></div>
    <div class="card">${S.strategies.length ? `<table><thead><tr><th style="width:28%">策略</th><th>配置项</th><th>更新时间</th><th>操作</th></tr></thead><tbody>${rows}</tbody></table>` : '<div class="empty">还没有策略。新建一个策略，再在「设备台账」里给某台设备选择它（或设为默认策略）。</div>'}</div>
    <div class="hint">用法：新建策略 → 在设备台账编辑设备时选择「下发策略」；或把策略设为默认（未单独指定策略的设备都用它）。客户端收到后写入本地配置，并在下次心跳前生效。</div>`;
  $('#new-strategy').addEventListener('click', () => openStrategyEdit(null));
  $$('[data-edit-strategy]').forEach(b => b.addEventListener('click', () => openStrategyEdit(S.strategies.find(x => String(x.id) === b.dataset.editStrategy))));
  $$('[data-del-strategy]').forEach(b => b.addEventListener('click', async () => {
    const st = S.strategies.find(x => String(x.id) === b.dataset.delStrategy);
    if (!st) return;
    if (!confirm('确定删除策略「' + st.name + '」？使用它的设备会变为无策略。')) return;
    try { await api('/api/admin/strategies/' + st.id, { method: 'DELETE' }); toast('已删除'); await switchTab('strategies'); }
    catch (e) { toast(e.message, true); }
  }));
}

function openStrategyEdit(x) {
  const opts = x ? JSON.stringify(x.config_options || {}, null, 2) : '{\n  "enable-audio": "Y"\n}';
  const quick = S.options.map(o => `<button type="button" data-k="${esc(o.key)}" data-v="${esc(o.default)}">${esc(o.label)} <span class="mono">${esc(o.key)}</span></button>`).join('');
  const html = `
    <label class="fld"><span>策略名称</span><input type="text" id="st-name" value="${esc(x ? x.name : '')}" placeholder="例如：默认办公策略"></label>
    <label class="fld"><span>说明</span><input type="text" id="st-desc" value="${esc(x ? x.description : '')}" placeholder="可选"></label>
    <label class="fld"><span><input type="checkbox" id="st-default" ${x && x.is_default ? 'checked' : ''}> 设为默认策略（未单独指定策略的设备都使用它）</span></label>
    <label class="fld"><span>配置项（JSON 对象：键 = RustDesk 配置项名称，值 = 字符串）</span><textarea id="st-opts" spellcheck="false">${esc(opts)}</textarea></label>
    <div class="quickopts">${quick}</div>
    <div class="small muted">点击上方按钮把配置项加入下方 JSON（例如 enable-audio = "Y" 允许音频）。Y=开，N=关。</div>`;
  const w = openModal(x ? '编辑策略' : '新建策略', html, async (modal) => {
    const name = $('#st-name', modal).value.trim();
    if (!name) throw new Error('请输入策略名称');
    let parsed;
    try { parsed = JSON.parse($('#st-opts', modal).value.trim() || '{}'); } catch (e) { throw new Error('配置项不是合法 JSON：' + e.message); }
    if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) throw new Error('配置项必须是 JSON 对象，如 {"enable-audio":"Y"}');
    const body = { name, description: $('#st-desc', modal).value.trim(), config_options: parsed, is_default: $('#st-default', modal).checked };
    if (x) await api('/api/admin/strategies/' + x.id, { method: 'PATCH', body });
    else await api('/api/admin/strategies', { method: 'POST', body });
    toast('策略已保存');
    await switchTab('strategies');
  });
  $$('.quickopts button', w).forEach(btn => btn.addEventListener('click', () => {
    try {
      const ta = $('#st-opts', w);
      let obj = JSON.parse(ta.value.trim() || '{}');
      obj[btn.dataset.k] = btn.dataset.v;
      ta.value = JSON.stringify(obj, null, 2);
    } catch (e) { /* ignore */ }
  }));
}

/* ------------------------------ 审计 ------------------------------ */
async function loadAudit() {
  const d = await api('/api/admin/audit?limit=500');
  const rows = (d.audit || []).map(r => `<tr>
      <td class="small muted">${esc(fmtTime(r.ts))}</td>
      <td>${esc(r.actor)}</td>
      <td>${esc(ACTION_LABELS[r.action] || r.action)}</td>
      <td class="mono">${esc(r.target)}</td>
      <td class="small">${esc(r.detail)}</td>
      <td class="small muted">${esc(r.ip)}</td></tr>`).join('');
  $('#main').innerHTML = `
    <div class="pagehead"><h2>审计日志</h2><span class="note">最近 500 条：登录/登出、后台修改、配置下发、地址簿操作、会话检测</span><span class="grow"></span>
      <input type="search" id="audit-search" placeholder="过滤 操作人 / 动作 / 对象 / 详情" style="max-width:260px">
      <button class="btn" id="audit-refresh">刷新</button></div>
    <div class="card">${rows ? `<div class="tablewrap"><table id="audit-table"><thead><tr><th>时间</th><th>操作人</th><th>动作</th><th>对象</th><th>详情</th><th>IP</th></tr></thead><tbody>${rows}</tbody></table></div>` : '<div class="empty">暂无记录</div>'}</div>`;
  $('#audit-refresh').addEventListener('click', () => switchTab('audit'));
  $('#audit-search').addEventListener('input', (ev) => {
    const q = ev.target.value.trim().toLowerCase();
    $$('#audit-table tbody tr').forEach(tr => { tr.style.display = (!q || tr.textContent.toLowerCase().includes(q)) ? '' : 'none'; });
  });
}

/* ------------------------------ 账号管理 ------------------------------ */
async function loadUsers() {
  const d = await api('/api/admin/users');
  S.users = d.users || [];
  const rows = S.users.map(u => `<tr>
      <td>${esc(u.id)}</td>
      <td><strong>${esc(u.username)}</strong> ${u.is_admin ? '<span class="badge blue">管理员</span>' : ''} ${u.disabled ? '<span class="badge">已禁用</span>' : ''}</td>
      <td>${esc(u.display_name || '')}</td>
      <td class="small muted">${esc(fmtTime(u.created_at))}</td>
      <td>
        <button class="btn small" data-user-pass="${u.id}">设密码</button>
        <button class="btn small" data-user-toggle="${u.id}">${u.disabled ? '启用' : '禁用'}</button>
        <button class="btn small" data-user-admin="${u.id}">${u.is_admin ? '取消管理员' : '设为管理员'}</button>
      </td></tr>`).join('');
  $('#main').innerHTML = `
    <div class="pagehead"><h2>账号管理</h2><span class="note">普通员工推荐在「邀请码」页生成邀请码，让他们在客户端自行注册；这里可直接创建管理员或补充账号</span><span class="grow"></span>
      <button class="btn primary" id="new-user">＋ 新建账号</button></div>
    <div class="card">${rows ? `<table><thead><tr><th>ID</th><th>用户名</th><th>显示名</th><th>创建时间</th><th>操作</th></tr></thead><tbody>${rows}</tbody></table>` : '<div class="empty">还没有账号</div>'}</div>
    <div class="hint">客户端登录：新客户端登录页输入这里的用户名和密码，或让员工使用邀请码自助注册。</div>`;
  $('#new-user').addEventListener('click', () => {
    openModal('新建账号', `
      <label class="fld"><span>用户名</span><input type="text" id="nu-name" autocomplete="off"></label>
      <label class="fld"><span>显示名</span><input type="text" id="nu-display"></label>
      <label class="fld"><span>密码（至少 6 位）</span><input type="password" id="nu-pass" autocomplete="new-password"></label>
      <label class="fld"><span><input type="checkbox" id="nu-admin"> 管理员（可进入本管理台）</span></label>`, async (w) => {
      const username = $('#nu-name', w).value.trim();
      const password = $('#nu-pass', w).value;
      if (!username) throw new Error('请输入用户名');
      if (password.length < 6) throw new Error('密码至少 6 位');
      await api('/api/admin/users', { method: 'POST', body: { username, display_name: $('#nu-display', w).value.trim(), password, is_admin: $('#nu-admin', w).checked } });
      toast('账号已创建');
      await switchTab('users');
    });
  });
  $$('[data-user-pass]').forEach(b => b.addEventListener('click', async () => {
    const id = Number(b.dataset.userPass);
    const pw = prompt('输入新密码（至少 6 位）');
    if (!pw) return;
    try { await api('/api/admin/users/' + id, { method: 'PATCH', body: { password: pw } }); toast('密码已修改（该账号已强制退出）'); }
    catch (e) { toast(e.message, true); }
  }));
  $$('[data-user-toggle]').forEach(b => b.addEventListener('click', async () => {
    const id = Number(b.dataset.userToggle);
    const u = S.users.find(x => x.id === id);
    if (!u) return;
    try { await api('/api/admin/users/' + id, { method: 'PATCH', body: { disabled: !u.disabled } }); toast('已更新'); await switchTab('users'); }
    catch (e) { toast(e.message, true); }
  }));
  $$('[data-user-admin]').forEach(b => b.addEventListener('click', async () => {
    const id = Number(b.dataset.userAdmin);
    const u = S.users.find(x => x.id === id);
    if (!u) return;
    if (u.username === S.user.name) { toast('不能取消自己的管理员', true); return; }
    try { await api('/api/admin/users/' + id, { method: 'PATCH', body: { is_admin: !u.is_admin } }); toast('已更新'); await switchTab('users'); }
    catch (e) { toast(e.message, true); }
  }));
}

/* ------------------------------ 邀请码 ------------------------------ */
async function loadInvites() {
  const d = await api('/api/admin/invites');
  const invites = d.invites || [];
  const statusText = { active: '可用', revoked: '已撤销', expired: '已过期', exhausted: '已用完' };
  const rows = invites.map(x => `<tr>
      <td><code>${esc(x.code)}</code>
        <button class="btn small" data-invite-copy="${esc(x.code)}">复制</button></td>
      <td>${x.used_count} / ${x.max_uses ? x.max_uses : '不限'}</td>
      <td>${x.expires_at ? esc(fmtTime(x.expires_at)) : '不限'}</td>
      <td>${esc(x.created_by || '')}</td>
      <td class="small muted">${esc(fmtTime(x.created_at))}</td>
      <td><span class="badge ${x.active ? 'blue' : ''}">${statusText[x.status] || esc(x.status)}</span></td>
      <td>
        ${x.revoked ? '' : `<button class="btn small" data-invite-revoke="${x.id}">撤销</button>`}
      </td></tr>`).join('');
  $('#main').innerHTML = `
    <div class="pagehead"><h2>邀请码</h2><span class="note">员工在客户端用邀请码自行注册账号；邀请码可设置有效期和使用次数</span><span class="grow"></span>
      <button class="btn primary" id="new-invite">＋ 新建邀请码</button></div>
    <div class="card">${rows ? `<div class="tablewrap"><table><thead><tr><th>邀请码</th><th>已使用 / 上限</th><th>过期时间</th><th>创建人</th><th>创建时间</th><th>状态</th><th>操作</th></tr></thead><tbody>${rows}</tbody></table></div>` : '<div class="empty">还没有邀请码</div>'}</div>
    <div class="hint">员工在客户端「邀请码注册」页面输入这里生成的邀请码，自行设置用户名和密码。普通用户只能看到归属自己的设备。撤销后的邀请码不能继续注册。</div>`;
  $('#new-invite').addEventListener('click', () => {
    openModal('新建邀请码', `
      <label class="fld"><span>最大使用次数（0 = 不限）</span><input type="number" min="0" id="ni-max" value="10"></label>
      <label class="fld"><span>有效期天数（0 = 永不过期）</span><input type="number" min="0" id="ni-days" value="7"></label>`, async (w) => {
      const maxUses = Number($('#ni-max', w).value || 0);
      const expiresDays = Number($('#ni-days', w).value || 0);
      if (!Number.isInteger(maxUses) || maxUses < 0) throw new Error('最大使用次数必须是非负整数');
      if (!Number.isInteger(expiresDays) || expiresDays < 0) throw new Error('有效期天数必须是非负整数');
      const res = await api('/api/admin/invites', {
        method: 'POST', body: { max_uses: maxUses, expires_days: expiresDays },
      });
      toast('邀请码已创建：' + res.invite.code);
      await switchTab('invites');
    }, '创建');
  });
  $$('[data-invite-copy]').forEach(b => b.addEventListener('click', async () => {
    const code = b.dataset.inviteCopy;
    if (await copyText(code)) toast('邀请码已复制');
    else prompt('邀请码', code);
  }));
  $$('[data-invite-revoke]').forEach(b => b.addEventListener('click', async () => {
    if (!confirm('确定撤销这个邀请码吗？撤销后将不能再用于注册。')) return;
    try {
      await api('/api/admin/invites/' + b.dataset.inviteRevoke, { method: 'PATCH', body: { revoked: true } });
      toast('邀请码已撤销');
      await switchTab('invites');
    } catch (e) { toast(e.message || String(e), true); }
  }));
}

/* ------------------------------ 共享地址簿 ------------------------------ */
async function loadBooks() {
  const d = await api('/api/admin/addressbooks');
  const books = d.books || [];
  const shared = books.find(b => b.guid === 'shared-company');
  const others = books.filter(b => b.guid !== 'shared-company');
  let peerRows = '';
  if (shared && shared.peers && shared.peers.length) {
    peerRows = `<div class="tablewrap"><table><thead><tr><th>ID</th><th>别名</th><th>主机名</th><th>使用人</th><th>平台</th><th>备注</th><th>标签</th></tr></thead><tbody>${
      shared.peers.map(p => `<tr><td class="mono">${esc(p.id)}</td><td>${esc(p.alias || '')}</td><td>${esc(p.hostname || '')}</td><td>${esc(p.username || '')}</td><td>${esc(p.platform || '')}</td><td class="small">${esc(p.note || '')}</td><td>${(p.tags || []).map(t => `<span class="badge">${esc(t)}</span>`).join('')}</td></tr>`).join('')
    }</tbody></table></div>`;
  } else peerRows = '<div class="empty">共享地址簿还没有设备。客户端首次上报 sysinfo 后会自动加入。</div>';
  $('#main').innerHTML = `
    <div class="pagehead"><h2>共享地址簿</h2><span class="note">客户端登录后可见；共享地址簿由所有登录账号共用</span></div>
    <div class="card"><h3 style="font-size:15px;margin-bottom:10px">${esc(shared ? shared.name : '公司共享地址簿')}</h3>${peerRows}</div>
    <div class="card"><h3 style="font-size:15px;margin-bottom:6px">个人地址簿</h3>
      <div class="small muted" style="margin-bottom:8px">每个账号有一个自己的个人地址簿，只对本人可见。</div>
      ${others.length ? others.map(b => `<div style="padding:4px 0">${esc(b.name)}（${esc(b.owner || '—')}）· ${esc(b.peer_count ?? 0)} 条</div>`).join('') : '<div class="muted">暂无个人地址簿记录</div>'}
    </div>`;
}

/* ------------------------------ 客户端下载 ------------------------------ */
async function loadClientDownload(platform = null) {
  if (platform) S.clientPlatform = platform;
  const D = await api('/api/admin/client-packages');
  const packages = D.packages || {};
  const history = D.history || {};
  const platforms = [
    { key: 'windows', label: 'Windows 客户端', note: 'Windows x64 · zip', ext: '.zip', accept: '.zip,application/zip', content: 'application/zip', link: '/download/client' },
    { key: 'macos', label: 'macOS 客户端', note: 'Apple Silicon（arm64）· DMG', ext: '.dmg', accept: '.dmg,application/x-apple-diskimage', content: 'application/x-apple-diskimage', link: '/download/client/macos' },
    { key: 'android', label: 'Android 主控端', note: 'Android · APK', ext: '.apk', accept: '.apk,application/vnd.android.package-archive', content: 'application/vnd.android.package-archive', link: '/download/client/android' },
  ];
  const active = platforms.find(p => p.key === S.clientPlatform) || platforms[0];
  S.clientPlatform = active.key;
  const pkg = packages[active.key];
  const versions = history[active.key] || [];
  const link = location.origin + active.link;
  const tabs = platforms.map(p =>
    `<button class="btn ${p.key === active.key ? 'primary' : ''}" data-client-platform="${p.key}">${esc(p.label)}</button>`
  ).join('');
  const packageInfo = pkg
    ? `<div class="tablewrap"><table><thead><tr><th>文件名</th><th>版本</th><th>构建日期</th><th>大小</th><th>上传时间</th><th>上传人</th></tr></thead>
        <tbody><tr><td>${esc(pkg.filename)}</td><td>${esc(pkg.version || '—')}</td><td>${esc(pkg.buildDate || '—')}</td><td>${(pkg.size / 1024 / 1024).toFixed(2)} MB</td><td>${fmtTime(pkg.uploadedAt)}</td><td>${esc(pkg.uploadedBy || '—')}</td></tr></tbody></table></div>
        <div class="small muted" style="margin-top:8px">SHA-256：<span class="mono" style="word-break:break-all">${esc(pkg.sha256)}</span></div>`
    : `<div class="empty">尚未上传 ${esc(active.label)}安装包。</div>`;
  const downloadButton = pkg
    ? `<a class="btn primary" href="${esc(active.link)}" target="_blank" rel="noopener">下载最新 ${esc(active.label)}</a>`
    : `<span class="btn" style="opacity:.45">尚未发布</span>`;
  const historyRows = versions.map(v => `<tr>
      <td>${esc(v.version || '—')}</td>
      <td>${esc(v.filename)}</td>
      <td>${esc(v.buildDate || '—')}</td>
      <td class="small" style="white-space:pre-wrap;word-break:break-word;min-width:220px;max-width:420px;vertical-align:top">${esc(v.releaseNotes || '—')}</td>
      <td>${(v.size / 1024 / 1024).toFixed(2)} MB</td>
      <td>${fmtTime(v.uploadedAt)}</td>
      <td>${esc(v.uploadedBy || '—')}</td>
      <td style="white-space:nowrap"><a class="btn small" href="${esc(v.downloadPath)}" target="_blank" rel="noopener">下载</a>
        <button class="btn small danger" data-delete-client-version="${v.id}" data-client-version="${esc(v.version || '')}">删除</button></td>
    </tr>`).join('');
  const historyInfo = versions.length
    ? `<div class="tablewrap"><table><thead><tr><th>版本</th><th>文件名</th><th>构建日期</th><th>更新说明</th><th>大小</th><th>上传时间</th><th>上传人</th><th>操作</th></tr></thead><tbody>${historyRows}</tbody></table></div>`
    : '<div class="small muted">暂无历史版本。上传新版本后，旧版本会保留在这里。</div>';

  $('#main').innerHTML = `
    <div class="pagehead"><h2>客户端下载</h2><span class="note">按平台查看最新版和历史版本</span><span class="grow"></span>
      <button class="btn primary" id="client-upload-open">上传新版本</button></div>
    <div style="display:flex;gap:8px;margin-bottom:14px">${tabs}</div>
    <div class="card">
      <div style="display:flex;align-items:center;gap:10px;flex-wrap:wrap;margin-bottom:10px">
        <h3 style="font-size:15px">当前最新版本</h3><span class="small muted">${esc(active.note)}</span>
      </div>
      ${packageInfo}
      <div style="display:flex;gap:8px;align-items:center;flex-wrap:wrap;margin-top:14px">
        ${downloadButton}
        <button class="btn" id="copy-client-url" data-copy-client-url="${esc(link)}">复制公开下载链接</button>
      </div>
      <label class="fld" style="margin-top:14px"><span>公开下载链接（无需管理员登录）</span>
        <input type="text" id="client-download-url" readonly value="${esc(link)}">
      </label>
      ${pkg ? `<label class="fld" style="margin-top:14px"><span>更新说明（客户端更新弹窗和钉钉群通知共用）</span>
        <textarea id="client-release-notes" style="min-height:90px;font-family:inherit">${esc(pkg.releaseNotes || '')}</textarea>
      </label>
      <div style="display:flex;gap:8px;align-items:center;flex-wrap:wrap">
        <button class="btn" id="client-save-notes">保存更新说明</button>
        <button class="btn primary" id="client-send-notify">${pkg.notifiedAt ? '重新发送钉钉群通知' : '发送钉钉群通知'}</button>
        <span class="small muted" id="client-notify-status">${pkg.notifiedAt ? '上次发送：' + fmtTime(pkg.notifiedAt) : '尚未发送群通知'}</span>
      </div>` : ''}
    </div>
    <div class="card">
      <h3 style="font-size:15px;margin-bottom:10px">历史版本（${versions.length}）</h3>
      ${historyInfo}
    </div>
    <div class="hint">公开下载链接始终指向当前最新版本。历史版本可按需单独下载或删除；当前最新版本不能删除，上传新版本后旧版本才会进入历史版本。相同版本号再次上传会替换该版本记录。</div>`;

  $$('[data-client-platform]').forEach(btn => btn.addEventListener('click', () => {
    loadClientDownload(btn.dataset.clientPlatform).catch(e => toast(e.message || String(e), true));
  }));
  $('#copy-client-url').addEventListener('click', async () => {
    if (await copyText(link)) toast('下载链接已复制');
    else prompt('公开下载链接', link);
  });
  $$('[data-delete-client-version]').forEach(btn => {
    btn.addEventListener('click', async () => {
      const version = btn.dataset.clientVersion || '';
      if (!confirm(`确定删除 ${active.label} 历史版本 ${version} 吗？\n删除后该版本将无法下载，且不可恢复。`)) return;
      btn.disabled = true;
      try {
        await api(`/api/admin/client-packages/${active.key}/${btn.dataset.deleteClientVersion}`, { method: 'DELETE' });
        toast(`已删除 ${active.label} ${version}`);
        await loadClientDownload(active.key);
      } catch (e) {
        btn.disabled = false;
        toast(e.message || String(e), true);
      }
    });
  });
  if ($('#client-release-notes')) {
    $('#client-save-notes').addEventListener('click', async () => {
      const btn = $('#client-save-notes');
      btn.disabled = true;
      try {
        await api(`/api/admin/client-packages/${active.key}/${pkg.id}`, {
          method: 'PATCH', body: { releaseNotes: $('#client-release-notes').value },
        });
        toast('更新说明已保存');
        await loadClientDownload(active.key);
      } catch (e) {
        btn.disabled = false;
        toast(e.message || String(e), true);
      }
    });
    $('#client-send-notify').addEventListener('click', async () => {
      const notes = $('#client-release-notes').value.trim();
      if (!notes) return toast('请先填写更新说明', true);
      if (notes !== (pkg.releaseNotes || '').trim()) return toast('请先保存更新说明', true);
      if (!confirm(`确定把 ${active.label} ${pkg.version} 的更新通知发送到钉钉群吗？\n\n${notes}`)) return;
      const btn = $('#client-send-notify');
      btn.disabled = true;
      try {
        await api(`/api/admin/client-packages/${active.key}/${pkg.id}/notify`, { method: 'POST' });
        toast('钉钉群通知已发送');
        await loadClientDownload(active.key);
      } catch (e) {
        btn.disabled = false;
        toast(e.message || String(e), true);
      }
    });
  }
  $('#client-upload-open').addEventListener('click', () => openClientUploadDialog(active));
}

function openClientUploadDialog(platform) {
  openModal(`上传 ${platform.label}新版本`, `
    <label class="fld"><span>版本号（必填）</span><input type="text" id="cu-version" placeholder="例如 1.5.6"></label>
    <label class="fld"><span>构建日期（选填）</span><input type="text" id="cu-build-date" placeholder="例如 2026-12-28"></label>
    <label class="fld"><span>更新说明（选填，留空自动生成）</span><textarea id="cu-notes" style="min-height:90px;font-family:inherit" placeholder="例如：修复若干问题，优化使用体验"></textarea></label>
    <label class="fld"><span>${esc(platform.label)} ${esc(platform.ext)} 文件（最大 256 MB）</span><input type="file" id="cu-file" accept="${esc(platform.accept)}"></label>
    <div class="small muted">上传后会立即成为当前最新版本并自动发送钉钉群通知；旧版本保留在历史版本中，相同版本号会替换该版本记录。通知失败时可在下方手动重新发送。</div>`,
    async (wrap) => {
      const version = $('#cu-version', wrap).value.trim();
      if (!version) throw new Error('请填写版本号');
      const notes = $('#cu-notes', wrap).value.trim();
      if (notes.length > 4000 || encodeURIComponent(notes).length > 6000) {
        throw new Error('更新说明过长（不能超过 4000 字，编码后不能超过 6000 字符），请精简后再上传');
      }
      const file = $('#cu-file', wrap).files[0];
      if (!file) throw new Error(`请选择 ${platform.label}${platform.ext} 文件`);
      if (!file.name.toLowerCase().endsWith(platform.ext)) throw new Error(`请选择 ${platform.ext} 文件`);
      if (file.size > 256 * 1024 * 1024) throw new Error('文件不能超过 256 MB');
      const saveBtn = $('#modal-save', wrap);
      saveBtn.textContent = '上传中…';
      try {
        const buf = await file.arrayBuffer();
        const r = await fetch(`/api/admin/client-packages/${platform.key}`, {
          method: 'POST',
          headers: {
            'Authorization': 'Bearer ' + S.token,
            'Content-Type': platform.content,
            'X-Package-Filename': encodeURIComponent(file.name),
            'X-Package-Version': encodeURIComponent(version),
            'X-Package-Build-Date': encodeURIComponent($('#cu-build-date', wrap).value.trim()),
            'X-Package-Release-Notes': encodeURIComponent(notes),
          },
          body: buf,
        });
        let data = null;
        try { data = await r.json(); } catch (e) {}
        if (r.status === 401) {
          clearLogin();
          renderLogin();
          throw new Error('登录已过期，请重新登录');
        }
        if (!r.ok) throw new Error((data && data.error) ? data.error : ('上传失败 HTTP ' + r.status));
        S.clientPlatform = platform.key;
        const notification = data && data.notification;
        if (notification && notification.sent) {
          toast(`${platform.label} ${version} 已发布，并已发送钉钉群通知`);
        } else if (notification) {
          toast(`${platform.label} ${version} 已发布；钉钉通知未发送：${notification.error || '未知原因'}`, true);
        } else {
          toast(`${platform.label} ${version} 已发布`);
        }
        await switchTab('download');
      } finally {
        saveBtn.textContent = '上传并发布';
      }
    }, '上传并发布');
}

/* ------------------------------ 启动 ------------------------------ */
(async function boot() {
  if (!S.token) { renderLogin(); return; }
  try {
    const u = await api('/api/currentUser', { method: 'POST', body: { id: '', uuid: '' } });
    if (!u || !u.is_admin) { clearLogin(); renderLogin('该账号不是管理员'); return; }
    S.user = u;
    renderShell();
  } catch (e) {
    if (S.token) { clearLogin(); renderLogin(); }
  }
})();
