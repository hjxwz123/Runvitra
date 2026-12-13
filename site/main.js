/* Runvitra 介绍页
   1. 语言：中文 / English，跟随浏览器，可切换并记住。
   2. 首屏镜头：WebGL 把一张实时刷新的示例进程表画进一面玻璃镜头（中心放大、边缘折射），
      四段色环同时是 CPU、内存、磁盘、网络的读数。没有 WebGL 时退回 2D，没有脚本时是截图。
   3. 进场动画；细节列表点亮右边的界面部件。特色、“一个窗口”、透镜表和功能演示在 sections.js。 */
(function () {
  'use strict'

  var root = document.documentElement
  var reduceMotion = window.matchMedia('(prefers-reduced-motion: reduce)')
  var isZh = function () { return root.lang === 'zh-CN' }
  var t = function (zh, en) { return isZh() ? zh : en }

  /* ---------------- 语言 ---------------- */

  var meta = {
    'zh-CN': { title: 'Runvitra：macOS 任务管理器', desc: 'Runvitra 是免费开源的 macOS 任务管理器：进程、端口、GPU 和风扇，在一个窗口里看清。' },
    en: { title: 'Runvitra: a task manager for macOS', desc: 'Runvitra is a free, open-source task manager for macOS: processes, ports, GPU and fans, clear in one window.' }
  }
  var swaps = []
  document.querySelectorAll('[data-src-en],[data-alt-en],[data-placeholder-en],[data-label-en]').forEach(function (el) {
    swaps.push({
      el: el,
      src: [el.getAttribute('src'), el.getAttribute('data-src-en')],
      alt: [el.getAttribute('alt'), el.getAttribute('data-alt-en')],
      ph: [el.getAttribute('placeholder'), el.getAttribute('data-placeholder-en')],
      label: [el.getAttribute('aria-label'), el.getAttribute('data-label-en')]
    })
  })
  var langListeners = []
  // 给 sections.js 用：取当前语言的文字、监听语言切换。
  window.RV = { t: t, isZh: isZh, reduceMotion: reduceMotion, onLang: function (fn) { langListeners.push(fn) } }

  function applyLang(lang, remember) {
    root.lang = lang
    var zh = lang === 'zh-CN'
    var i = zh ? 0 : 1
    document.title = meta[lang].title
    var d = document.querySelector('meta[name="description"]')
    if (d) d.setAttribute('content', meta[lang].desc)
    swaps.forEach(function (s) {
      if (s.src[1]) s.el.setAttribute('src', s.src[i])
      if (s.alt[1]) s.el.setAttribute('alt', s.alt[i])
      if (s.ph[1]) s.el.setAttribute('placeholder', s.ph[i])
      if (s.label[1]) s.el.setAttribute('aria-label', s.label[i])
    })
    document.querySelectorAll('[data-set-lang]').forEach(function (b) {
      b.setAttribute('aria-pressed', String(b.getAttribute('data-set-lang') === lang))
    })
    var nav = document.querySelector('.nav nav')
    if (nav) nav.setAttribute('aria-label', zh ? '页面' : 'Page')
    var seg = document.querySelector('.seg')
    if (seg) seg.setAttribute('aria-label', zh ? '界面语言' : 'Language')
    var gauges = document.querySelector('.gauges')
    if (gauges) gauges.setAttribute('aria-label', zh ? '示例整机指标' : 'Sample system readings')
    if (remember) { try { localStorage.setItem('runvitra-lang', lang) } catch (e) {} }
    langListeners.forEach(function (fn) { fn() })
  }
  document.querySelectorAll('[data-lang-toggle]').forEach(function (b) {
    b.addEventListener('click', function () { applyLang(isZh() ? 'en' : 'zh-CN', true) })
  })
  document.querySelectorAll('[data-set-lang]').forEach(function (b) {
    b.addEventListener('click', function () { applyLang(b.getAttribute('data-set-lang'), true) })
  })

  /* ---------------- 进场 ---------------- */

  function setupReveal() {
    var groups = document.querySelectorAll('main > section, .footer')
    groups.forEach(function (g) {
      var items = g.querySelectorAll('[data-reveal]')
      items.forEach(function (el, k) { el.style.setProperty('--delay', Math.min(k * 80, 480) + 'ms') })
    })
    var targets = document.querySelectorAll('[data-reveal], .cta-stage')
    if (!('IntersectionObserver' in window)) {
      targets.forEach(function (el) { el.classList.add('is-in') })
      return
    }
    var io = new IntersectionObserver(function (entries) {
      entries.forEach(function (e) {
        if (!e.isIntersecting) return
        e.target.classList.add('is-in')
        var typed = e.target.querySelector('.typed')
        if (typed) typeIn(typed)
        io.unobserve(e.target)
      })
    }, { rootMargin: '0px 0px -8% 0px', threshold: 0.12 })
    targets.forEach(function (el) { io.observe(el) })
  }

  // “用法”第一步：在搜索框里一个字一个字打出 :3000（没有脚本时直接显示全文）。
  document.querySelectorAll('.typed').forEach(function (el) { if (!reduceMotion.matches) el.textContent = '' })
  function typeIn(el) {
    var text = el.getAttribute('data-type') || ''
    if (reduceMotion.matches) { el.textContent = text; return }
    var k = 0
    var timer = setInterval(function () {
      k += 1
      el.textContent = text.slice(0, k)
      if (k >= text.length) clearInterval(timer)
    }, 130)
  }

  /* ---------------- 细节：指到哪个，点亮哪个 ---------------- */

  function setupFeatures() {
    var spot = document.querySelector('.spot')
    if (!spot) return
    var nameEl = spot.querySelector('.spot-name')
    var descEl = spot.querySelector('.spot-desc')
    var buttons = Array.prototype.slice.call(document.querySelectorAll('.fcol button'))
    var frags = {}
    spot.querySelectorAll('.frag').forEach(function (f) { frags[f.getAttribute('data-frag')] = f })
    var pressed = document.querySelector('.fcol button[aria-pressed="true"]')
    var active = pressed ? pressed.getAttribute('data-f') : ''
    function show(btn) {
      var key = btn.getAttribute('data-f')
      if (key === active) return
      active = key
      buttons.forEach(function (b) { b.setAttribute('aria-pressed', String(b === btn)) })
      Object.keys(frags).forEach(function (k) { frags[k].hidden = k !== key })
      nameEl.replaceChildren.apply(nameEl, Array.prototype.map.call(btn.childNodes, function (n) { return n.cloneNode(true) }))
      var desc = btn.nextElementSibling
      descEl.replaceChildren.apply(descEl, Array.prototype.map.call(desc.childNodes, function (n) { return n.cloneNode(true) }))
    }
    buttons.forEach(function (b) {
      b.addEventListener('mouseenter', function () { show(b) })
      b.addEventListener('focus', function () { show(b) })
      b.addEventListener('click', function () { show(b) })
    })
  }

  /* ---------------- 示例进程 ---------------- */

  var MB = 1048576
  var GB = 1073741824
  // [名称, PID, 用户, 端口（null = 无权限读取）, 基准 CPU %, 内存字节, 图标颜色]
  var SAMPLE = {
    app: [
      ['Runvitra', 8068, 'lin', [], 1.1, 131 * MB, 'ring'],
      ['Safari', 512, 'lin', [], 3.4, 412 * MB, '#2f8cff'],
      ['Xcode', 1290, 'lin', [], 5.6, 1.84 * GB, '#3d7bf5'],
      ['Terminal', 733, 'lin', [], 0.4, 96 * MB, '#2b2f3a'],
      ['Music', 902, 'lin', [], 0.9, 188 * MB, '#fa4a64'],
      ['Mail', 645, 'lin', [], 0.2, 154 * MB, '#3a9bff'],
      ['Finder', 334, 'lin', [], 0.1, 22.3 * MB, '#4aa8ff']
    ],
    bg: [
      ['node', 4127, 'lin', ['TCP 3000', '5173'], 2.1, 184 * MB, '#3b8f4a'],
      ['postgres', 2210, 'lin', ['TCP 5432'], 0.3, 61 * MB, '#336791'],
      ['redis-server', 2214, 'lin', ['TCP 6379'], 0.2, 9.8 * MB, '#c6302b'],
      ['python3', 5530, 'lin', ['TCP 8000'], 0.8, 72 * MB, '#3572a5'],
      ['nginx', 2301, 'lin', ['TCP 8080', '8443'], 0.0, 6.1 * MB, '#2b9a48'],
      ['Safari Web Content', 1544, 'lin', [], 2.6, 286 * MB, '#2f8cff'],
      ['SourceKitService', 1310, 'lin', [], 3.8, 760 * MB, '#3d7bf5'],
      ['com.apple.WebKit.Networking', 1532, 'lin', [], 0.4, 38 * MB, '#2f8cff'],
      ['rapportd', 456, 'lin', ['TCP 49152'], 0.0, 7.4 * MB, '#555c74'],
      ['ssh-agent', 880, 'lin', [], 0.0, 2.1 * MB, '#555c74']
    ],
    sys: [
      ['WindowServer', 164, '_windowserver', null, 4.6, 412 * MB],
      ['kernel_task', 0, 'root', null, 3.9, 1.21 * GB],
      ['mds_stores', 428, 'root', null, 1.6, 40 * MB],
      ['launchd', 1, 'root', null, 0.2, 11 * MB],
      ['coreaudiod', 251, '_coreaudiod', null, 0.7, 19 * MB],
      ['mdworker_shared', 6120, 'lin', [], 0.6, 24 * MB],
      ['mDNSResponder', 272, '_mdnsresponder', null, 0.2, 8.6 * MB],
      ['bluetoothd', 301, 'root', null, 0.2, 14 * MB],
      ['trustd', 158, 'root', null, 0.3, 21 * MB],
      ['logd', 97, 'root', null, 0.4, 33 * MB],
      ['cloudd', 520, 'lin', [], 0.2, 41 * MB],
      ['powerd', 92, 'root', null, 0.1, 6.2 * MB],
      ['configd', 104, 'root', null, 0.1, 9.1 * MB],
      ['cfprefsd', 412, 'lin', [], 0.1, 7.7 * MB],
      ['locationd', 140, '_locationd', null, 0.1, 18 * MB],
      ['airportd', 233, 'root', null, 0.1, 12 * MB],
      ['photoanalysisd', 1802, 'lin', [], 0.0, 66 * MB],
      ['softwareupdated', 618, 'root', null, 0.0, 15 * MB],
      ['syspolicyd', 380, 'root', null, 0.0, 17 * MB],
      ['opendirectoryd', 120, 'root', null, 0.0, 13 * MB],
      ['notifyd', 113, 'root', null, 0.0, 3.2 * MB],
      ['usbmuxd', 160, '_usbmux', null, 0.0, 4.4 * MB]
    ]
  }
  var procs = []
  ;['app', 'bg', 'sys'].forEach(function (group) {
    SAMPLE[group].forEach(function (r) {
      procs.push({ group: group, name: r[0], pid: r[1], user: r[2], ports: r[3], base: r[4], cpu: r[4], mem: r[5], memBase: r[5], icon: r[6] || '#3a4160' })
    })
  })
  var system = { cpu: 27, mem: 71, disk: 1.5, net: 4.1 }

  function rnd(seed) { var x = Math.sin(seed) * 43758.5453; return x - Math.floor(x) }
  var tickCount = 0
  function step() {
    tickCount++
    var total = 0
    procs.forEach(function (p, k) {
      var wave = Math.sin(tickCount * 0.7 + k * 1.9) * 0.35 + (rnd(tickCount * 13.1 + k) - 0.5) * 0.5
      p.cpu = Math.max(0, p.base * (1 + wave) + (p.base > 2 ? (rnd(k + tickCount) - 0.5) * 1.2 : 0))
      if (p.base === 0) p.cpu = rnd(tickCount * 3.3 + k) > 0.92 ? 0.1 : 0
      p.mem = p.memBase * (1 + (rnd(k * 7 + tickCount * 0.3) - 0.5) * 0.02)
      total += p.cpu
    })
    system.cpu = Math.min(99, total + 2.4)
    system.mem = 70 + Math.sin(tickCount * 0.21) * 1.6
    system.disk = Math.max(0.1, 1.4 + Math.sin(tickCount * 0.9) * 1.1 + rnd(tickCount) * 0.8)
    system.net = Math.max(0.4, 4 + Math.sin(tickCount * 0.5) * 3 + rnd(tickCount * 2) * 2.5)
  }

  function fmtMem(b) {
    if (b >= GB) return (b / GB).toFixed(2) + ' GB'
    var m = b / MB
    return (m >= 100 ? m.toFixed(0) : m.toFixed(1)) + ' MB'
  }
  function fmtCPU(v) { return v.toFixed(1) + '%' }
  function portText(p) { return p.ports && p.ports.length ? p.ports.join(', ') : '' }

  /* ---------------- 镜头 ---------------- */

  var lens = document.getElementById('lens')
  var canvas = document.getElementById('lens-canvas')
  var ringSvg = document.getElementById('lens-ring')
  var search = document.getElementById('lens-search')
  var status = document.getElementById('lens-status')

  var WALL_W = 700
  var ROW = 30
  var TOP = 150      // 表格上方：页面标题和一排透镜磁贴，和 Runvitra 的进程页一样
  var HEAD = TOP + 36
  var COLS = { icon: 22, name: 46, pid: 292, port: 306, cpu: 498, mem: 598, user: 614 }
  var rows = []      // 表上的每一行：{type, y, proc?, label?}
  var wallH = 0

  function layoutRows() {
    rows = []
    var y = HEAD
    var groups = [
      ['app', t('应用', 'Apps')],
      ['bg', t('后台进程', 'Background processes')],
      ['sys', t('macOS 系统进程', 'macOS system processes')]
    ]
    groups.forEach(function (g) {
      var list = procs.filter(function (p) { return p.group === g[0] })
      rows.push({ type: 'group', y: y, label: g[1] + ' · ' + list.length })
      y += ROW
      list.forEach(function (p) { rows.push({ type: 'proc', y: y, proc: p }); p.y = y; y += ROW })
    })
    wallH = y + 24
  }

  var state = {
    selected: null,
    hover: null,
    focus: { x: 0, y: 0 },
    target: { x: 0, y: 0 },
    r: 300,          // 镜头半径（CSS 像素）
    dpr: 1,
    stacked: false,
    visible: true,
    userDriven: false,
    lastInput: 0
  }

  var wall = document.createElement('canvas')
  var wctx = wall.getContext('2d')
  var TS = 2         // 纹理比例：纹理像素 / CSS 像素

  var FONT = '"Stack Sans Text", "PingFang SC", "Hiragino Sans GB", "Noto Sans CJK SC", "Noto Sans SC", sans-serif'
  var C = { bg: '#0f1328', ink: '#eef1fb', muted: '#9aa3c2', faint: 'rgba(255,255,255,0.06)', accent: '#5ee7ff', cpu: '#4f8dff', mem: '#a875ff', port: '#8fe6ff' }

  function roundRect(ctx, x, y, w, h, r) {
    ctx.beginPath()
    ctx.moveTo(x + r, y); ctx.arcTo(x + w, y, x + w, y + h, r); ctx.arcTo(x + w, y + h, x, y + h, r)
    ctx.arcTo(x, y + h, x, y, r); ctx.arcTo(x, y, x + w, y, r); ctx.closePath()
  }
  function drawLock(ctx, x, y) {
    ctx.fillStyle = C.muted
    roundRect(ctx, x, y + 4, 8, 6.5, 1.4); ctx.fill()
    ctx.strokeStyle = C.muted; ctx.lineWidth = 1.4
    ctx.beginPath(); ctx.arc(x + 4, y + 4, 2.4, Math.PI, 0); ctx.stroke()
  }
  // Runvitra 自己那一行画应用图标（同源 PNG，不会弄脏画布）；图标还没载入时先画四段色环
  var appIcon = new Image()
  appIcon.src = 'img/favicon.png'
  function drawRingIcon(ctx, x, y, s) {
    if (appIcon.complete && appIcon.naturalWidth) { ctx.drawImage(appIcon, x - s * 0.12, y - s * 0.12, s * 1.24, s * 1.24); return }
    var cx = x + s / 2, cy = y + s / 2, r = s * 0.36
    var cols = [C.cpu, C.mem, '#2ec97f', '#ff9b3d']
    ctx.lineWidth = s * 0.16
    for (var k = 0; k < 4; k++) {
      ctx.strokeStyle = cols[k]
      ctx.beginPath(); ctx.arc(cx, cy, r, (-95 + k * 90 + 6) * Math.PI / 180, (-5 + k * 90 - 6) * Math.PI / 180); ctx.stroke()
    }
  }

  function drawTop(ctx) {
    ctx.textBaseline = 'middle'
    ctx.textAlign = 'left'
    ctx.font = '500 20px ' + FONT
    ctx.fillStyle = C.ink
    ctx.fillText(t('进程', 'Processes'), 18, 32)
    var tiles = [
      [t('概览', 'Overview'), procs.length + t(' 个进程', ' processes'), C.accent],
      ['CPU', Math.round(system.cpu) + '%', C.cpu],
      [t('内存', 'Memory'), (system.mem * 0.16).toFixed(2) + ' GB', C.mem],
      [t('磁盘', 'Disk'), system.disk.toFixed(1) + ' MB/s', '#2ec97f'],
      [t('网络', 'Network'), '↓' + system.net.toFixed(1) + ' Kbps', '#ff9b3d']
    ]
    var x = 14, w = 128, gapX = 8
    tiles.forEach(function (tile, k) {
      ctx.fillStyle = k === 0 ? 'rgba(94,231,255,0.10)' : '#161b36'
      roundRect(ctx, x, 62, w, 66, 9); ctx.fill()
      if (k === 0) { ctx.strokeStyle = 'rgba(94,231,255,0.55)'; ctx.lineWidth = 1; roundRect(ctx, x + 0.5, 62.5, w - 1, 65, 9); ctx.stroke() }
      ctx.fillStyle = tile[2]
      ctx.beginPath(); ctx.arc(x + 15, 80, 3.5, 0, Math.PI * 2); ctx.fill()
      ctx.font = '500 12px ' + FONT
      ctx.fillStyle = C.muted
      ctx.fillText(tile[0], x + 25, 80)
      ctx.font = '500 15px ' + FONT
      ctx.fillStyle = C.ink
      ctx.fillText(tile[1], x + 11, 103)
      if (k > 0) {
        ctx.strokeStyle = tile[2]; ctx.lineWidth = 1.4
        ctx.beginPath()
        for (var i = 0; i <= 14; i++) {
          var v = 0.5 + 0.5 * Math.sin(i * 0.9 + k * 2 + tickCount * 0.8) * (0.4 + rnd(i + k * 31 + tickCount) * 0.6)
          var px = x + 10 + i * ((w - 20) / 14), py = 123 - v * 9
          if (i === 0) ctx.moveTo(px, py); else ctx.lineTo(px, py)
        }
        ctx.stroke()
      }
      x += w + gapX
    })
  }

  function drawWall() {
    var w = Math.round(WALL_W * TS), h = Math.round(wallH * TS)
    if (wall.width !== w || wall.height !== h) { wall.width = w; wall.height = h }
    var ctx = wctx
    ctx.setTransform(TS, 0, 0, TS, 0, 0)
    ctx.fillStyle = C.bg
    ctx.fillRect(0, 0, WALL_W, wallH)
    ctx.textBaseline = 'middle'

    // 表头
    ctx.font = '500 12.5px ' + FONT
    ctx.fillStyle = C.muted
    drawTop(ctx)
    var hy = TOP + 18 + 2
    ctx.textAlign = 'left'
    ctx.fillText(t('名称', 'Name'), COLS.name, hy)
    ctx.fillText(t('端口', 'Ports'), COLS.port, hy)
    ctx.fillText(t('用户', 'User'), COLS.user, hy)
    ctx.textAlign = 'right'
    ctx.fillText('PID', COLS.pid, hy)
    ctx.fillText('CPU', COLS.cpu, hy)
    ctx.fillText(t('内存', 'Memory'), COLS.mem, hy)
    ctx.fillStyle = C.faint
    ctx.fillRect(12, HEAD - 1, WALL_W - 24, 1)
    ctx.fillRect(12, TOP - 6, WALL_W - 24, 1)

    rows.forEach(function (row) {
      var cy = row.y + ROW / 2
      if (row.type === 'group') {
        ctx.textAlign = 'left'
        ctx.font = '500 12.5px ' + FONT
        ctx.fillStyle = C.muted
        ctx.fillText(row.label, 16, cy + 2)
        return
      }
      var p = row.proc
      var sel = state.selected === p
      if (sel) {
        ctx.fillStyle = 'rgba(94,231,255,0.14)'
        roundRect(ctx, 8, row.y + 1, WALL_W - 16, ROW - 2, 6); ctx.fill()
        ctx.fillStyle = C.accent
        roundRect(ctx, 8, row.y + 5, 3, ROW - 10, 1.5); ctx.fill()
      } else if (state.hover === p) {
        ctx.fillStyle = 'rgba(255,255,255,0.05)'
        roundRect(ctx, 8, row.y + 1, WALL_W - 16, ROW - 2, 6); ctx.fill()
      }
      // 图标
      if (p.icon === 'ring') drawRingIcon(ctx, COLS.icon - 1, cy - 9, 18)
      else { ctx.fillStyle = p.group === 'sys' ? '#262c47' : p.icon; roundRect(ctx, COLS.icon, cy - 8, 16, 16, 4); ctx.fill() }

      ctx.textAlign = 'left'
      ctx.font = (sel ? '500 ' : '400 ') + '14px ' + FONT
      ctx.fillStyle = C.ink
      var name = p.name
      var maxName = COLS.pid - COLS.name - 50
      if (ctx.measureText(name).width > maxName) {
        while (name.length > 4 && ctx.measureText(name + '…').width > maxName) name = name.slice(0, -1)
        name += '…'
      }
      ctx.fillText(name, COLS.name, cy)

      ctx.font = '400 13.5px ' + FONT
      ctx.textAlign = 'right'
      ctx.fillStyle = C.muted
      ctx.fillText(String(p.pid), COLS.pid, cy)

      ctx.textAlign = 'left'
      if (p.ports === null) drawLock(ctx, COLS.port, cy - 7)
      else { ctx.fillStyle = C.port; ctx.fillText(portText(p), COLS.port, cy) }

      ctx.textAlign = 'right'
      ctx.fillStyle = C.ink
      ctx.fillText(fmtCPU(p.cpu), COLS.cpu, cy)
      var cpuW = Math.min(1, p.cpu / 12) * 64
      ctx.fillStyle = C.cpu
      ctx.fillRect(COLS.cpu - cpuW, cy + 10, cpuW, 2)
      ctx.fillStyle = C.ink
      ctx.fillText(fmtMem(p.mem), COLS.mem, cy)
      var memW = Math.min(1, p.mem / (2 * GB)) * 72
      ctx.fillStyle = C.mem
      ctx.fillRect(COLS.mem - memW, cy + 10, memW, 2)

      ctx.textAlign = 'left'
      ctx.fillStyle = C.muted
      ctx.fillText(p.user, COLS.user, cy)
    })
  }

  /* ---- WebGL ---- */

  var gl = null, prog = null, tex = null, uni = {}, isGL2 = false, ctx2d = null
  var VS = 'attribute vec2 a;void main(){gl_Position=vec4(a,0.,1.);}'
  var FS = [
    'precision highp float;',
    'uniform vec2 uRes;uniform vec2 uFocus;uniform vec2 uWall;uniform float uR;uniform float uMag;uniform sampler2D uTex;',
    'const vec3 BG=vec3(0.059,0.075,0.157);',
    'vec3 wallAt(vec2 css){vec2 uv=css/uWall; if(uv.x<0.||uv.y<0.||uv.x>1.||uv.y>1.) return BG; return texture2D(uTex,uv).rgb;}',
    'void main(){',
    '  vec2 p=(gl_FragCoord.xy-0.5*uRes)/(0.5*uRes.x); p.y=-p.y;',
    '  float d=length(p);',
    '  float aa=1.5/(0.5*uRes.x);',
    '  float inside=1.-smoothstep(1.-aa,1.,d);',
    '  if(inside<=0.){gl_FragColor=vec4(0.);return;}',
    '  float m=1./uMag;',
    '  float edge=smoothstep(0.84,1.,d);',
    '  float f=m+(1.-m)*d*d*0.45+edge*edge*0.42;',
    '  vec2 off=p*uR;',
    '  vec3 col;',
    '  col.r=wallAt(uFocus+off*f*(1.+0.012*edge)).r;',
    '  col.g=wallAt(uFocus+off*f).g;',
    '  col.b=wallAt(uFocus+off*f*(1.-0.012*edge)).b;',
    '  float rim=smoothstep(0.90,1.,d);',
    '  float light=max(0.,dot(normalize(p+1e-5),vec2(-0.62,-0.78)));',
    '  col=mix(col,col*0.72,rim*0.55);',
    '  col+=vec3(0.75,0.9,1.)*pow(rim,3.)*light*0.22;',
    '  gl_FragColor=vec4(col*inside,inside);',
    '}'
  ].join('\n')

  function initGL() {
    var opts = { alpha: true, premultipliedAlpha: true, antialias: false, preserveDrawingBuffer: false, powerPreference: 'low-power' }
    gl = canvas.getContext('webgl2', opts)
    isGL2 = !!gl
    if (!gl) gl = canvas.getContext('webgl', opts) || canvas.getContext('experimental-webgl', opts)
    if (!gl) return false
    function sh(type, src) {
      var s = gl.createShader(type); gl.shaderSource(s, src); gl.compileShader(s)
      if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(s))
      return s
    }
    try {
      prog = gl.createProgram()
      gl.attachShader(prog, sh(gl.VERTEX_SHADER, VS))
      gl.attachShader(prog, sh(gl.FRAGMENT_SHADER, FS))
      gl.linkProgram(prog)
      if (!gl.getProgramParameter(prog, gl.LINK_STATUS)) throw new Error(gl.getProgramInfoLog(prog))
    } catch (e) { gl = null; return false }
    gl.useProgram(prog)
    var buf = gl.createBuffer()
    gl.bindBuffer(gl.ARRAY_BUFFER, buf)
    gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 1, -1, -1, 1, 1, 1]), gl.STATIC_DRAW)
    var a = gl.getAttribLocation(prog, 'a')
    gl.enableVertexAttribArray(a)
    gl.vertexAttribPointer(a, 2, gl.FLOAT, false, 0, 0)
    ;['uRes', 'uFocus', 'uWall', 'uR', 'uMag', 'uTex'].forEach(function (n) { uni[n] = gl.getUniformLocation(prog, n) })
    tex = gl.createTexture()
    gl.bindTexture(gl.TEXTURE_2D, tex)
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE)
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE)
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR)
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, isGL2 ? gl.LINEAR_MIPMAP_LINEAR : gl.LINEAR)
    var max = gl.getParameter(gl.MAX_TEXTURE_SIZE) || 4096
    while ((WALL_W * TS > max || 1700 * TS > max) && TS > 1) TS -= 0.25
    canvas.addEventListener('webglcontextlost', function (e) { e.preventDefault(); gl = null; fallback2D() })
    return true
  }

  function uploadWall() {
    if (!gl) return
    gl.bindTexture(gl.TEXTURE_2D, tex)
    gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, false)
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, wall)
    if (isGL2) gl.generateMipmap(gl.TEXTURE_2D)
  }

  var MAG = 1.32
  function mag() { return state.stacked ? 1.12 : MAG }

  function render() {
    if (gl) {
      gl.viewport(0, 0, canvas.width, canvas.height)
      gl.clearColor(0, 0, 0, 0)
      gl.clear(gl.COLOR_BUFFER_BIT)
      gl.uniform2f(uni.uRes, canvas.width, canvas.height)
      gl.uniform2f(uni.uFocus, state.focus.x, state.focus.y)
      gl.uniform2f(uni.uWall, WALL_W, wallH)
      gl.uniform1f(uni.uR, state.r)
      gl.uniform1f(uni.uMag, mag())
      gl.uniform1i(uni.uTex, 0)
      gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4)
    } else if (ctx2d) {
      var c = ctx2d, s = state.dpr, R = state.r
      c.setTransform(1, 0, 0, 1, 0, 0)
      c.clearRect(0, 0, canvas.width, canvas.height)
      c.save()
      c.scale(s, s)
      c.beginPath(); c.arc(R, R, R, 0, Math.PI * 2); c.clip()
      c.fillStyle = C.bg; c.fillRect(0, 0, 2 * R, 2 * R)
      c.translate(R, R)
      c.scale(mag(), mag())
      c.drawImage(wall, (-state.focus.x) , (-state.focus.y), WALL_W, wallH)
      c.restore()
    }
  }

  function fallback2D() {
    var fresh = canvas.cloneNode(false)
    canvas.parentNode.replaceChild(fresh, canvas)
    canvas = fresh
    ctx2d = canvas.getContext('2d')
    bindPointer()
    resizeCanvas()
    requestRender()
  }

  /* ---- 色环读数 ---- */

  var arcs = []
  var ARC_DEF = [
    { key: 'cpu', color: 'var(--cpu)', from: -95 },
    { key: 'mem', color: 'var(--mem)', from: -5 },
    { key: 'disk', color: 'var(--disk)', from: 85 },
    { key: 'net', color: 'var(--net)', from: 175 }
  ]
  var NS = 'http://www.w3.org/2000/svg'
  function arcPath(cx, cy, r, a0, a1) {
    var r0 = a0 * Math.PI / 180, r1 = a1 * Math.PI / 180
    return 'M' + (cx + r * Math.cos(r0)).toFixed(2) + ' ' + (cy + r * Math.sin(r0)).toFixed(2) +
      ' A' + r + ' ' + r + ' 0 0 1 ' + (cx + r * Math.cos(r1)).toFixed(2) + ' ' + (cy + r * Math.sin(r1)).toFixed(2)
  }
  function buildRing(size, ringR, ringW) {
    while (ringSvg.firstChild) ringSvg.removeChild(ringSvg.firstChild)
    ringSvg.setAttribute('viewBox', '0 0 ' + size + ' ' + size)
    ringSvg.style.setProperty('--ring-w', ringW + 'px')
    arcs = ARC_DEF.map(function (def) {
      var gap = 3.2
      var d = arcPath(size / 2, size / 2, ringR, def.from + gap, def.from + 90 - gap)
      var len = ringR * (90 - 2 * gap) * Math.PI / 180
      var track = document.createElementNS(NS, 'path')
      track.setAttribute('d', d); track.setAttribute('class', 'track')
      var fill = document.createElementNS(NS, 'path')
      fill.setAttribute('d', d); fill.setAttribute('class', 'fill'); fill.setAttribute('stroke', def.color)
      fill.style.strokeDasharray = len + ' ' + len
      fill.style.strokeDashoffset = String(len)
      ringSvg.appendChild(track); ringSvg.appendChild(fill)
      return { key: def.key, fill: fill, len: len }
    })
    updateGauges(true)
  }
  function gaugeLevel(key) {
    if (key === 'cpu') return system.cpu / 100
    if (key === 'mem') return system.mem / 100
    if (key === 'disk') return Math.min(1, system.disk / 6)
    return Math.min(1, system.net / 16)
  }
  var gaugeText = {}
  document.querySelectorAll('[data-g]').forEach(function (b) { gaugeText[b.getAttribute('data-g')] = b })
  function updateGauges(skipText) {
    if (lens.classList.contains('is-open')) {
      arcs.forEach(function (a) { a.fill.style.strokeDashoffset = String(a.len * (1 - Math.max(0.04, gaugeLevel(a.key)))) })
    }
    if (skipText) return
    if (gaugeText.cpu) gaugeText.cpu.textContent = Math.round(system.cpu) + '%'
    if (gaugeText.mem) gaugeText.mem.textContent = Math.round(system.mem) + '%'
    if (gaugeText.disk) gaugeText.disk.textContent = system.disk.toFixed(1) + ' MB/s'
    if (gaugeText.net) gaugeText.net.textContent = '↓' + system.net.toFixed(1) + ' Kbps'
  }

  /* ---- 布局 ---- */

  var hero = document.querySelector('.hero')
  var copy = document.querySelector('.hero-copy')
  var box = lens ? lens.querySelector('.lens-box') : null
  var nav = document.querySelector('.nav')

  function layout() {
    if (!lens) return
    var W = document.documentElement.clientWidth
    var H = window.innerHeight
    state.stacked = W <= 900
    var r, ringW, gap = 10, rim, cx, cy, size
    if (!state.stacked) {
      var heroH = hero.offsetHeight
      r = Math.max(240, Math.min(H * 0.46, W * 0.31))
      ringW = Math.max(10, Math.min(18, r * 0.034))
      rim = gap + ringW + 4
      cx = W - r * 0.72
      // 色环的上沿留在导航下面，不从“GitHub”“中文”这些链接后面穿过。
      var navH = nav ? nav.offsetHeight : 0
      cy = Math.max(navH + 16 + r + gap + ringW, heroH * 0.54)
      var copyRight = copy.getBoundingClientRect().right - hero.getBoundingClientRect().left
      var minLeft = copyRight + 36
      if (cx - r - rim < minLeft) cx = minLeft + r + rim
      size = 2 * (r + rim)
      var left = cx - r - rim
      lens.style.setProperty('--lx', left + 'px')
      lens.style.setProperty('--bx', '0px')
      lens.style.setProperty('--ly', (cy - r - rim) + 'px')
      lens.style.setProperty('--ld', size + 'px')
      lens.style.removeProperty('--stack-h')
    } else {
      r = W * 0.47
      ringW = Math.max(8, Math.min(14, r * 0.05))
      rim = gap + ringW + 4
      size = 2 * (r + rim)
      lens.style.setProperty('--lx', '0px')
      lens.style.setProperty('--bx', (W / 2 - r - rim) + 'px')
      lens.style.setProperty('--ly', '6px')
      lens.style.setProperty('--ld', size + 'px')
      lens.style.setProperty('--stack-h', Math.round(2 * (r + rim) + 12) + 'px')
    }
    lens.style.setProperty('--rim', rim + 'px')
    state.r = r
    buildRing(size, r + gap + ringW / 2, ringW)
    resizeCanvas()
    state.target.x = focusX()
    if (state.selected) state.target.y = focusY(state.selected)
    state.focus.x = state.target.x
    state.focus.y = state.target.y
    requestRender()
  }

  function resizeCanvas() {
    var d = state.r * 2
    var dpr = Math.min(window.devicePixelRatio || 1, 2)
    if (d * dpr > 1900) dpr = 1900 / d
    state.dpr = dpr
    var px = Math.round(d * dpr)
    if (canvas.width !== px) { canvas.width = px; canvas.height = px }
  }

  /* ---- 动画循环（只在需要时画） ---- */

  var raf = 0, last = 0
  function requestRender() {
    if (raf || !state.visible) return
    raf = requestAnimationFrame(frame)
  }
  function frame(now) {
    raf = 0
    var dt = last ? Math.min(0.05, (now - last) / 1000) : 0.016
    last = now
    var k = reduceMotion.matches ? 1 : 1 - Math.exp(-dt * 5.5)
    state.focus.x += (state.target.x - state.focus.x) * k
    state.focus.y += (state.target.y - state.focus.y) * k
    render()
    if (Math.abs(state.target.y - state.focus.y) > 0.25 || Math.abs(state.target.x - state.focus.x) > 0.25) requestRender()
    else { state.focus.x = state.target.x; state.focus.y = state.target.y; last = 0 }
  }

  function focusX() { return state.stacked ? 176 : 256 }
  // 选中行尽量放在镜头中心，但镜头里不露出表格以外的空白。
  function focusY(p) {
    var y = p.y + ROW / 2
    var reach = state.r * (state.stacked ? 0.8 : 0.66)
    return Math.max(reach, Math.min(wallH - reach * 0.9, y))
  }
  function select(p, announce) {
    state.selected = p
    if (p) {
      state.target.y = focusY(p)
      state.target.x = focusX()
    }
    drawWall(); uploadWall(); requestRender()
    if (announce && status) status.textContent = describe(p)
  }

  function describe(p, count) {
    if (!p) return t('没有匹配的进程。', 'No matching process.')
    var ports = p.ports === null ? t('端口无权限读取', 'ports not readable') : (p.ports.length ? p.ports.join(', ') : t('没有监听端口', 'no listening ports'))
    var head = count > 1 ? t('找到 ' + count + ' 个，正在看 ', count + ' matches, showing ') : ''
    return head + p.name + t('（PID ' + p.pid + '，' + ports + '，CPU ' + fmtCPU(p.cpu) + '，内存 ' + fmtMem(p.mem) + '）',
      ' (PID ' + p.pid + ', ' + ports + ', CPU ' + fmtCPU(p.cpu) + ', memory ' + fmtMem(p.mem) + ')')
  }

  /* ---- 搜索：名称、PID、:端口；纯数字同时匹配 PID 和端口（和 Runvitra 一样） ---- */

  var matches = [], matchIndex = 0
  function matchProcs(q) {
    q = q.trim().toLowerCase()
    if (!q) return []
    var portOnly = q.charAt(0) === ':'
    var num = portOnly ? q.slice(1) : q
    var isNum = /^\d+$/.test(num)
    return procs.filter(function (p) {
      var portHit = isNum && p.ports && p.ports.some(function (s) { return s.replace(/\D/g, '') === num })
      if (portOnly) return portHit
      if (isNum && (String(p.pid) === num || portHit)) return true
      return p.name.toLowerCase().indexOf(q) !== -1 || p.user.toLowerCase().indexOf(q) === 0
    })
  }
  function runSearch(q, announce) {
    matches = matchProcs(q)
    matchIndex = 0
    state.userDriven = !!q.trim()
    state.lastInput = performance.now()
    document.querySelectorAll('.tokens button').forEach(function (b) { b.setAttribute('aria-pressed', String(b.getAttribute('data-q') === q)) })
    if (!q.trim()) { if (status) status.textContent = idleHint(); return }
    select(matches[0] || null, false)
    if (announce !== false && status) status.textContent = describe(matches[0], matches.length)
  }
  function idleHint() { return '' }

  function bindSearch() {
    if (!search) return
    search.addEventListener('input', function () { runSearch(search.value) })
    search.addEventListener('keydown', function (e) {
      if (e.key === 'Enter' && matches.length > 1) {
        e.preventDefault()
        matchIndex = (matchIndex + 1) % matches.length
        select(matches[matchIndex], false)
        if (status) status.textContent = describe(matches[matchIndex], matches.length)
      } else if (e.key === 'Escape') {
        search.value = ''; runSearch('')
      }
    })
    document.querySelectorAll('.tokens button').forEach(function (b) {
      b.setAttribute('aria-pressed', 'false')
      b.addEventListener('click', function () {
        var q = b.getAttribute('data-q')
        search.value = q
        runSearch(q)
      })
    })
  }

  /* ---- 指针：悬停高亮、点按选中 ---- */

  function wallPointAt(clientX, clientY) {
    var rect = canvas.getBoundingClientRect()
    var px = ((clientX - rect.left) / rect.width) * 2 - 1
    var py = ((clientY - rect.top) / rect.height) * 2 - 1
    var d = Math.sqrt(px * px + py * py)
    if (d > 1) return null
    var m = 1 / mag()
    var f
    if (gl) {
      var e = Math.min(1, Math.max(0, (d - 0.84) / 0.16)); e = e * e * (3 - 2 * e)
      f = m + (1 - m) * d * d * 0.45 + e * e * 0.42
    } else f = m
    return { x: state.focus.x + px * state.r * f, y: state.focus.y + py * state.r * f }
  }
  function procAt(pt) {
    if (!pt) return null
    for (var k = 0; k < rows.length; k++) {
      var row = rows[k]
      if (row.type === 'proc' && pt.y >= row.y && pt.y < row.y + ROW) return row.proc
    }
    return null
  }
  function bindPointer() {
    canvas.addEventListener('pointermove', function (e) {
      if (e.pointerType !== 'mouse') return
      var p = procAt(wallPointAt(e.clientX, e.clientY))
      if (p !== state.hover) { state.hover = p; drawWall(); uploadWall(); requestRender() }
      canvas.style.cursor = p ? 'pointer' : 'default'
    })
    canvas.addEventListener('pointerleave', function () {
      if (state.hover) { state.hover = null; drawWall(); uploadWall(); requestRender() }
    })
    canvas.addEventListener('click', function (e) {
      var p = procAt(wallPointAt(e.clientX, e.clientY))
      if (!p) return
      state.userDriven = true
      state.lastInput = performance.now()
      select(p, true)
    })
  }

  /* ---- 巡游：没人操作时，镜头每隔几秒移到下一个值得看的进程 ---- */

  var TOUR = ['Runvitra', 'node', 'WindowServer', 'Xcode', 'postgres', 'kernel_task', 'Safari Web Content', 'mds_stores']
  var tourIndex = 0
  function tour() {
    if (reduceMotion.matches || !state.visible || document.hidden) return
    if (state.userDriven || (search && document.activeElement === search)) return
    if (performance.now() - state.lastInput < 8000) return
    tourIndex = (tourIndex + 1) % TOUR.length
    var name = TOUR[tourIndex]
    var p = procs.find(function (x) { return x.name === name })
    if (p) select(p, false)
  }

  /* ---- 启动 ---- */

  function startLens() {
    if (!lens || !canvas) return
    layoutRows()
    var ok = false
    try { ok = initGL() } catch (e) { ok = false }
    if (!ok) { ctx2d = canvas.getContext('2d') }
    bindPointer()
    bindSearch()
    step()
    var first = procs.find(function (x) { return x.name === 'node' })
    state.selected = first
    tourIndex = TOUR.indexOf('node')
    layout()
    state.focus.y = state.target.y
    drawWall(); uploadWall()
    lens.classList.add('is-live')
    if (status) status.textContent = idleHint()
    updateGauges()
    requestAnimationFrame(function () {
      render()
      lens.classList.add('is-open')
      setTimeout(function () { updateGauges(true) }, 60)
    })

    var resizeTimer = 0
    window.addEventListener('resize', function () {
      clearTimeout(resizeTimer)
      resizeTimer = setTimeout(layout, 120)
    })
    if ('IntersectionObserver' in window) {
      new IntersectionObserver(function (entries) {
        state.visible = entries[0].isIntersecting
        if (state.visible) requestRender()
      }).observe(hero)
    }
    document.addEventListener('visibilitychange', function () { if (!document.hidden) requestRender() })

    // 每 2 秒刷新一次，和 Runvitra 的默认间隔一样；看不见时不刷新。
    setInterval(function () {
      if (!state.visible || document.hidden) return
      step()
      drawWall(); uploadWall(); requestRender()
      updateGauges()
    }, 2000)
    setInterval(tour, 4200)

    langListeners.push(function () {
      layoutRows(); drawWall(); uploadWall(); requestRender()
      if (search && search.value.trim()) runSearch(search.value)
      else if (status) status.textContent = idleHint()
    })
  }

  /* ---------------- 开始 ---------------- */

  applyLang(root.lang === 'en' ? 'en' : 'zh-CN', false)
  setupReveal()
  setupFeatures()
  var fontsReady = document.fonts && document.fonts.load ? Promise.all([
    document.fonts.load('400 14px "Stack Sans Text"'),
    document.fonts.load('500 14px "Stack Sans Text"')
  ]).catch(function () {}) : Promise.resolve()
  Promise.race([fontsReady, new Promise(function (r) { setTimeout(r, 1200) })]).then(startLens)
})()
