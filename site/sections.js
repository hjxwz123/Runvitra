/* Runvitra 介绍页：首屏以下的三块交互。
   1. 一个窗口：桌面上这一节钉在屏幕上，往下滚就按 Runvitra 侧栏的顺序一页一页换过去；
      手机、减少动态效果或没有脚本时，是一排可以横向拖动的界面。
   2. 一张表，七个透镜：示例进程每 2 秒刷新；换透镜就换列和排序，点表头排序，行按新顺序滑到位置上。
   3. 功能演示：右边一条条往下读，左边的演示跟着换；每个演示都能动手试。
   4. 特色：六行字，读到哪一行哪一行亮，行里的小界面跟着动。 */
(function () {
  'use strict'

  var RV = window.RV || { t: function (zh) { return zh }, isZh: function () { return true }, reduceMotion: window.matchMedia('(prefers-reduced-motion: reduce)'), onLang: function () {} }
  var t = RV.t
  var reduce = RV.reduceMotion
  var clamp = function (v, a, b) { return Math.max(a, Math.min(b, v)) }
  var LOCK = '<svg class="lock" viewBox="0 0 12 14" aria-hidden="true"><rect x="1" y="6" width="10" height="7.5" rx="1.6" fill="currentColor"/><path d="M3.4 6V4.3a2.6 2.6 0 0 1 5.2 0V6" fill="none" stroke="currentColor" stroke-width="1.6"/></svg>'

  function both(zh, en) {
    var f = document.createDocumentFragment()
    var a = document.createElement('span'); a.className = 'l-zh'; a.textContent = zh
    var b = document.createElement('span'); b.className = 'l-en'; b.textContent = en
    f.appendChild(a); f.appendChild(b)
    return f
  }
  // 只在看得见的时候跑：离开屏幕就停，回来再开。
  function whileVisible(el, start, stop, margin) {
    if (!('IntersectionObserver' in window)) { start(); return }
    new IntersectionObserver(function (es) {
      es.forEach(function (e) { if (e.isIntersecting) start(); else stop() })
    }, { rootMargin: margin || '0px' }).observe(el)
  }
  // 桌面上演示叠在一个台子上，只有当前那个在动；其余的计时器空转不画。
  function live(el) {
    var item = el.closest('.x-item'), sec = el.closest('.extras')
    return !sec || !sec.classList.contains('is-stage') || (item && item.classList.contains('is-active'))
  }
  function pressOnly(group, btn) {
    group.querySelectorAll('button').forEach(function (b) { b.setAttribute('aria-pressed', String(b === btn)) })
  }

  /* =====================================================================
     1. 一个窗口，七个页面
     ===================================================================== */

  function setupScene() {
    var section = document.getElementById('window')
    if (!section) return
    var scene = section.querySelector('.scene')
    var main = section.querySelector('.scene-main')
    var reel = section.querySelector('.reel')
    var panels = Array.prototype.slice.call(reel.querySelectorAll('.panel'))
    var side = section.querySelector('.side')
    var sideBtns = Array.prototype.slice.call(side.querySelectorAll('button'))
    var text = section.querySelector('.reel-text')
    var nameEl = text.querySelector('.reel-name')
    var factEl = text.querySelector('.reel-fact')
    var countEl = text.querySelector('.now')
    var n = panels.length
    var current = -1
    var pinned = false
    var geo = { top: 0, total: 1, step: 1 }
    var pinQuery = window.matchMedia('(min-width: 901px) and (min-height: 560px)')

    var hl = document.createElement('span')
    hl.className = 'side-hl'
    side.appendChild(hl)

    function setActive(k) {
      if (k === current) return
      current = k
      var p = panels[k]
      text.classList.add('is-swapping')
      setTimeout(function () {
        nameEl.replaceChildren(both(p.getAttribute('data-name-zh'), p.getAttribute('data-name-en')))
        factEl.replaceChildren(both(p.getAttribute('data-fact-zh'), p.getAttribute('data-fact-en')))
        countEl.textContent = String(k + 1)
        text.classList.remove('is-swapping')
      }, reduce.matches ? 0 : 160)
      sideBtns.forEach(function (b, j) { b.setAttribute('aria-pressed', String(b.getAttribute('data-go') === p.getAttribute('data-key'))) })
      var btn = sideBtns.filter(function (b) { return b.getAttribute('data-go') === p.getAttribute('data-key') })[0]
      if (btn) {
        var r = btn.getBoundingClientRect(), s = side.getBoundingClientRect()
        hl.style.transform = 'translate(' + (r.left - s.left) + 'px,' + (r.top - s.top) + 'px)'
        hl.style.width = r.width + 'px'
        hl.style.height = r.height + 'px'
        if (!pinned && btn.scrollIntoView && side.scrollWidth > side.clientWidth) {
          side.scrollTo({ left: btn.offsetLeft - 16, behavior: reduce.matches ? 'auto' : 'smooth' })
        }
      }
      panels.forEach(function (q, j) {
        var img = q.querySelector('img')
        if (Math.abs(j - k) <= 1 && img.loading === 'lazy') img.loading = 'eager'
      })
    }

    /* ---- 钉住：滚动的进度决定停在哪一页 ---- */
    function measure() {
      var mw = main.clientWidth
      var pw = Math.min(mw - 120, (window.innerHeight - 250) * 1180 / 677)
      pw = Math.max(420, pw)
      section.style.setProperty('--pw', pw + 'px')
      geo.step = pw + 56
      geo.top = scene.getBoundingClientRect().top + window.scrollY
      geo.total = Math.max(1, scene.offsetHeight - window.innerHeight)
    }
    // 每一页停留一段，中间那段滑过去：x 是 0…n-1 的连续位置。
    function dwell(x) {
      var i = Math.floor(x), f = x - i
      var g = clamp((f - 0.28) / 0.44, 0, 1)
      g = g * g * (3 - 2 * g)
      return Math.min(n - 1, i + g)
    }
    var ticking = false
    function paintPinned() {
      ticking = false
      var p = clamp((window.scrollY - geo.top) / geo.total, 0, 1)
      var pos = dwell(p * (n - 1) * 0.999 + 0.0005)
      reel.style.transform = 'translate3d(' + (-pos * geo.step).toFixed(1) + 'px,0,0)'
      // 看过的页向左淡出，后面的页在右边暗着等
      panels.forEach(function (q, j) {
        var d = j - pos
        var o = d < 0 ? Math.max(0, 1 + d * 1.8) : Math.max(0.16, 1 - d * 0.84)
        q.style.opacity = o.toFixed(3)
        q.style.visibility = o < 0.02 ? 'hidden' : ''
        q.style.transform = 'scale(' + (1 - Math.min(Math.abs(d), 1) * 0.06).toFixed(4) + ')'
      })
      setActive(Math.round(pos))
    }
    function onScroll() { if (pinned && !ticking) { ticking = true; requestAnimationFrame(paintPinned) } }

    /* ---- 不钉住：一排可以横向拖动的界面 ---- */
    function centre(p) { return p.offsetLeft + p.offsetWidth / 2 }
    function nearest() {
      var mid = reel.scrollLeft + reel.clientWidth / 2, best = 0, bestD = Infinity
      panels.forEach(function (p, k) { var d = Math.abs(centre(p) - mid); if (d < bestD) { bestD = d; best = k } })
      return best
    }
    var rticking = false
    function paintReel() {
      rticking = false
      var mid = reel.scrollLeft + reel.clientWidth / 2
      var span = n > 1 ? centre(panels[1]) - centre(panels[0]) : reel.clientWidth
      panels.forEach(function (p) {
        var a = Math.min(Math.abs((centre(p) - mid) / span), 1.6)
        p.style.opacity = Math.max(0.3, 1 - a * 0.7).toFixed(3)
        p.style.transform = ''
      })
      setActive(nearest())
    }
    function goReel(k) {
      k = clamp(k, 0, n - 1)
      reel.scrollTo({ left: centre(panels[k]) - reel.clientWidth / 2, behavior: reduce.matches ? 'auto' : 'smooth' })
    }
    reel.addEventListener('scroll', function () { if (!pinned && !rticking) { rticking = true; requestAnimationFrame(paintReel) } }, { passive: true })
    reel.addEventListener('keydown', function (e) {
      var step = { ArrowRight: 1, ArrowLeft: -1 }[e.key]
      if (!step) return
      e.preventDefault()
      go(current + step)
    })
    // 鼠标拖动（不钉住时）
    var drag = null, dragged = false
    reel.addEventListener('pointerdown', function (e) {
      if (pinned || e.pointerType !== 'mouse' || e.button !== 0) return
      drag = { x: e.clientX, left: reel.scrollLeft }; dragged = false
    })
    window.addEventListener('pointermove', function (e) {
      if (!drag) return
      var dx = e.clientX - drag.x
      if (!dragged && Math.abs(dx) > 4) { dragged = true; reel.classList.add('is-drag') }
      if (dragged) reel.scrollLeft = drag.left - dx
    })
    window.addEventListener('pointerup', function () {
      if (!drag) return
      drag = null
      if (dragged) { reel.classList.remove('is-drag'); goReel(nearest()); setTimeout(function () { dragged = false }, 0) }
    })
    panels.forEach(function (p, k) { p.addEventListener('click', function () { if (!dragged && k !== current) go(k) }) })

    function go(k) {
      k = clamp(k, 0, n - 1)
      if (!pinned) { goReel(k); return }
      // 停在这一页停留段的正中间
      var y = geo.top + (k / (n - 1)) * geo.total
      window.scrollTo({ top: y, behavior: reduce.matches ? 'auto' : 'smooth' })
    }
    sideBtns.forEach(function (b) {
      b.addEventListener('click', function () {
        var k = panels.findIndex(function (p) { return p.getAttribute('data-key') === b.getAttribute('data-go') })
        if (k >= 0) go(k)
      })
    })

    function setMode() {
      var want = pinQuery.matches && !reduce.matches
      pinned = want
      section.classList.toggle('is-pinned', want)
      scene.style.height = want ? (n * 52 + 100) + 'vh' : ''
      reel.style.transform = ''
      panels.forEach(function (q) { q.style.transform = ''; q.style.opacity = ''; q.style.visibility = '' })
      current = -1
      if (want) { measure(); paintPinned() } else { section.style.removeProperty('--pw'); paintReel() }
    }
    window.addEventListener('scroll', onScroll, { passive: true })
    window.addEventListener('resize', function () { if (pinned) { measure(); paintPinned() } else paintReel() })
    pinQuery.addEventListener('change', setMode)
    reduce.addEventListener('change', setMode)
    RV.onLang(function () { var k = current; current = -1; setActive(Math.max(0, k)); if (pinned) measure() })
    // 图片和字体加载完，节的高度会变：重新量一次。
    window.addEventListener('load', function () { if (pinned) { measure(); paintPinned() } })
    setMode()
  }

  /* =====================================================================
     2. 一张表，七个透镜（示例数据）
     ===================================================================== */

  var KB = 1024, MB = 1048576, GB = 1073741824
  // 读不到 = null（无权限，画锁）；没有这项 = undefined（不支持，画 —）
  var PROCS = [
    { name: 'python3', c: '#3572a5', pid: 5530, user: 'lin', ports: ['TCP 8000'], cpu: 12.4, cpuTime: 2810, threads: 9, wake: 6, mem: 1.12 * GB, comp: 180 * MB, real: 940 * MB, energy: 21.3, sleep: false, dR: 2.1 * MB, dW: 340 * KB, dRT: 4.2 * GB, dWT: 610 * MB, nS: 1.2 * KB, nR: 3.4 * KB, nST: 18 * MB, nRT: 92 * MB, pS: 21400, pR: 70100, gpu: 18.2, gpuTime: 1760 },
    { name: 'WindowServer', c: '#2b3354', pid: 154, user: '_windowserver', ports: null, cpu: 4.1, cpuTime: 5120, threads: 23, wake: 120, mem: 412 * MB, comp: 88 * MB, real: 386 * MB, energy: 9.8, sleep: false, dR: null, dW: null, dRT: null, dWT: null, nS: 0, nR: 0, nST: 0, nRT: 0, pS: 0, pR: 0, gpu: 7.8, gpuTime: 2210 },
    { name: 'Xcode', c: '#3d7bf5', pid: 1290, user: 'lin', ports: [], cpu: 5.6, cpuTime: 3600, threads: 48, wake: 30, mem: 1.84 * GB, comp: 210 * MB, real: 1.21 * GB, energy: 7.5, sleep: false, dR: 180 * KB, dW: 1.2 * MB, dRT: 2.8 * GB, dWT: 1.9 * GB, nS: 0.4 * KB, nR: 2.2 * KB, nST: 6 * MB, nRT: 240 * MB, pS: 8800, pR: 190000, gpu: 0.4, gpuTime: 96 },
    { name: 'Safari', c: '#2f8cff', pid: 512, user: 'lin', ports: [], cpu: 3.4, cpuTime: 1820, threads: 14, wake: 18, mem: 412 * MB, comp: 61 * MB, real: 270 * MB, energy: 4.1, sleep: false, dR: 12 * KB, dW: 40 * KB, dRT: 1.2 * GB, dWT: 640 * MB, nS: 3.2 * KB, nR: 48 * KB, nST: 120 * MB, nRT: 2.1 * GB, pS: 182000, pR: 1610000, gpu: 0.6, gpuTime: 210 },
    { name: 'Safari Web Content', c: '#2f8cff', pid: 1544, user: 'lin', ports: [], cpu: 2.6, cpuTime: 940, threads: 21, wake: 42, mem: 286 * MB, comp: 40 * MB, real: 220 * MB, energy: 6.3, sleep: false, dR: 4 * KB, dW: 8 * KB, dRT: 310 * MB, dWT: 96 * MB, nS: 0, nR: 0, nST: 0, nRT: 0, pS: 0, pR: 0, gpu: 3.1, gpuTime: 455 },
    { name: 'kernel_task', c: '#2b3354', pid: 0, user: 'root', ports: null, cpu: 3.1, cpuTime: 9800, threads: 520, wake: 410, mem: 1.38 * GB, comp: 0, real: 1.38 * GB, energy: 8.2, sleep: false, dR: null, dW: null, dRT: null, dWT: null, nS: 6.1 * KB, nR: 9.8 * KB, nST: 410 * MB, nRT: 1.3 * GB, pS: 905000, pR: 1420000, gpu: 0, gpuTime: 0 },
    { name: 'node', c: '#3b8f4a', pid: 4127, user: 'lin', ports: ['TCP 3000', '5173'], cpu: 2.1, cpuTime: 760, threads: 11, wake: 12, mem: 184 * MB, comp: 12 * MB, real: 160 * MB, energy: 3.1, sleep: false, dR: 30 * KB, dW: 22 * KB, dRT: 510 * MB, dWT: 230 * MB, nS: 18 * KB, nR: 6 * KB, nST: 64 * MB, nRT: 21 * MB, pS: 51000, pR: 43000, gpu: 0, gpuTime: 0 },
    { name: 'mds_stores', c: '#2b3354', pid: 431, user: 'root', ports: null, cpu: 1.4, cpuTime: 640, threads: 7, wake: 25, mem: 96 * MB, comp: 30 * MB, real: 70 * MB, energy: 3.0, sleep: false, dR: null, dW: null, dRT: null, dWT: null, nS: 0, nR: 0, nST: 0, nRT: 0, pS: 0, pR: 0, gpu: 0, gpuTime: 0 },
    { name: 'Runvitra', c: 'ring', pid: 8068, user: 'lin', ports: [], cpu: 1.1, cpuTime: 260, threads: 12, wake: 6, mem: 131 * MB, comp: 8 * MB, real: 118 * MB, energy: 1.2, sleep: false, dR: 2 * KB, dW: 6 * KB, dRT: 48 * MB, dWT: 12 * MB, nS: 0, nR: 0, nST: 0.2 * MB, nRT: 1.1 * MB, pS: 310, pR: 920, gpu: 0.3, gpuTime: 41 },
    { name: 'Music', c: '#fa4a64', pid: 902, user: 'lin', ports: [], cpu: 0.9, cpuTime: 410, threads: 19, wake: 8, mem: 188 * MB, comp: 22 * MB, real: 150 * MB, energy: 2.0, sleep: true, dR: 96 * KB, dW: 0, dRT: 880 * MB, dWT: 14 * MB, nS: 0.6 * KB, nR: 22 * KB, nST: 9 * MB, nRT: 610 * MB, pS: 7200, pR: 460000, gpu: 0.2, gpuTime: 30 },
    { name: 'postgres', c: '#336791', pid: 2210, user: 'lin', ports: ['TCP 5432'], cpu: 0.3, cpuTime: 90, threads: 6, wake: 4, mem: 61 * MB, comp: 2 * MB, real: 48 * MB, energy: 0.6, sleep: false, dR: 8 * KB, dW: 16 * KB, dRT: 160 * MB, dWT: 210 * MB, nS: 2 * KB, nR: 1.5 * KB, nST: 12 * MB, nRT: 9 * MB, pS: 15000, pR: 13000, gpu: 0, gpuTime: 0 }
  ]
  PROCS.forEach(function (p) { p.base = { cpu: p.cpu, gpu: p.gpu, energy: p.energy, wake: p.wake, dR: p.dR, dW: p.dW, nS: p.nS, nR: p.nR } })

  function fmtPct(v) { return v.toFixed(1) + '%' }
  function fmtSize(v) {
    if (v >= GB) return (v / GB).toFixed(2) + ' GB'
    if (v >= MB) return (v / MB).toFixed(v >= 100 * MB ? 0 : 1) + ' MB'
    if (v >= KB) return (v / KB).toFixed(v >= 100 * KB ? 0 : 1) + ' KB'
    return Math.round(v) + ' B'
  }
  function fmtRate(v) { return fmtSize(v) + '/s' }
  function fmtTime(s) {
    s = Math.round(s)
    var h = Math.floor(s / 3600), m = Math.floor(s / 60) % 60, x = s % 60
    return h + ':' + (m < 10 ? '0' : '') + m + ':' + (x < 10 ? '0' : '') + x
  }
  function fmtInt(v) { return Math.round(v).toLocaleString('en-US') }
  function fmtPorts(p) { return p === null ? null : p.length ? p.join(', ') : '' }

  var COLS = {
    name: { zh: '名称', en: 'Name', text: true },
    pid: { zh: 'PID', en: 'PID', get: function (p) { return p.pid }, fmt: String },
    user: { zh: '用户', en: 'User', text: true, get: function (p) { return p.user }, fmt: String },
    ports: { zh: '端口', en: 'Ports', text: true, port: true, get: function (p) { return fmtPorts(p.ports) }, sortv: function (p) { return p.ports && p.ports.length ? 100000 - parseInt(p.ports[0].replace(/\D/g, ''), 10) : -1 } },
    cpu: { zh: 'CPU', en: 'CPU', get: function (p) { return p.cpu }, fmt: fmtPct },
    cpuPct: { zh: '% CPU', en: '% CPU', get: function (p) { return p.cpu }, fmt: fmtPct },
    cpuTime: { zh: 'CPU 时间', en: 'CPU Time', get: function (p) { return p.cpuTime }, fmt: fmtTime },
    threads: { zh: '线程', en: 'Threads', get: function (p) { return p.threads }, fmt: fmtInt },
    wake: { zh: '空闲唤醒', en: 'Idle Wake Ups', get: function (p) { return p.wake }, fmt: fmtInt },
    mem: { zh: '内存', en: 'Memory', get: function (p) { return p.mem }, fmt: fmtSize },
    comp: { zh: '被压缩', en: 'Compressed', get: function (p) { return p.comp }, fmt: fmtSize },
    real: { zh: '实际内存', en: 'Real Memory', get: function (p) { return p.real }, fmt: fmtSize },
    energy: { zh: '能耗分数', en: 'Energy Score', get: function (p) { return p.energy }, fmt: function (v) { return v.toFixed(1) } },
    sleep: { zh: '阻止睡眠', en: 'Preventing Sleep', text: true, get: function (p) { return p.sleep ? t('是', 'Yes') : t('否', 'No') }, sortv: function (p) { return p.sleep ? 1 : 0 } },
    disk: { zh: '磁盘', en: 'Disk', get: function (p) { return p.dR === null ? null : p.dR + p.dW }, fmt: fmtRate },
    dR: { zh: '读取', en: 'Read', get: function (p) { return p.dR }, fmt: fmtRate },
    dW: { zh: '写入', en: 'Written', get: function (p) { return p.dW }, fmt: fmtRate },
    dRT: { zh: '读取总量', en: 'Bytes Read', get: function (p) { return p.dRT }, fmt: fmtSize },
    dWT: { zh: '写入总量', en: 'Bytes Written', get: function (p) { return p.dWT }, fmt: fmtSize },
    net: { zh: '网络', en: 'Network', get: function (p) { return p.nS + p.nR }, fmt: fmtRate },
    nST: { zh: '发送字节', en: 'Sent Bytes', get: function (p) { return p.nST }, fmt: fmtSize },
    nRT: { zh: '接收字节', en: 'Rcvd Bytes', get: function (p) { return p.nRT }, fmt: fmtSize },
    pS: { zh: '发送包', en: 'Sent Packets', get: function (p) { return p.pS }, fmt: fmtInt },
    pR: { zh: '接收包', en: 'Rcvd Packets', get: function (p) { return p.pR }, fmt: fmtInt },
    gpu: { zh: 'GPU', en: 'GPU', get: function (p) { return p.gpu }, fmt: fmtPct },
    gpuPct: { zh: '% GPU', en: '% GPU', get: function (p) { return p.gpu }, fmt: fmtPct },
    gpuTime: { zh: 'GPU 时间', en: 'GPU Time', get: function (p) { return p.gpuTime }, fmt: fmtTime }
  }
  var LENSES = {
    overview: { cols: ['name', 'pid', 'ports', 'cpu', 'mem', 'disk', 'net', 'gpu'], sort: 'cpu', zh: '每个进程最要紧的几列：CPU、内存、磁盘、网络和 GPU，加上它监听的端口。', en: 'The columns that matter most for each process: CPU, memory, disk, network and GPU, plus the ports it listens on.' },
    cpu: { cols: ['name', 'cpuPct', 'cpuTime', 'threads', 'wake', 'gpuPct', 'gpuTime', 'pid', 'user'], sort: 'cpuPct', zh: '% CPU、CPU 时间、线程和空闲唤醒：谁在占处理器，一眼看到。', en: '% CPU, CPU time, threads and idle wake-ups: see at a glance what holds the processor.' },
    memory: { cols: ['name', 'mem', 'comp', 'real', 'threads', 'pid', 'user'], sort: 'mem', zh: '内存、被压缩和实际内存分成三列。', en: 'Memory, compressed and real memory in three columns.' },
    energy: { cols: ['name', 'energy', 'wake', 'sleep', 'cpu', 'gpu', 'pid'], sort: 'energy', zh: '能耗分数、空闲唤醒和阻止睡眠：找出是谁不让 Mac 睡。', en: 'Energy score, idle wake-ups and sleep prevention: find what keeps your Mac awake.' },
    disk: { cols: ['name', 'dR', 'dW', 'dRT', 'dWT', 'pid', 'user'], sort: 'dR', zh: '每秒读写和累计读写分开。别的用户的进程读不到，就画一把锁。', en: 'Read and write rates apart from totals. Other users’ processes can’t be read, so they get a lock.' },
    network: { cols: ['name', 'nST', 'nRT', 'pS', 'pR', 'ports', 'pid'], sort: 'nRT', zh: '每个进程收发的字节和包，旁边就是它监听的端口。', en: 'Bytes and packets each process sends and receives, next to the ports it listens on.' },
    gpu: { cols: ['name', 'gpuPct', 'gpuTime', 'cpu', 'pid', 'user'], sort: 'gpuPct', zh: '每个进程的 % GPU 和 GPU 时间，来自显卡驱动报告的数字；驱动不报告时显示“不支持”。', en: 'Each process’s % GPU and GPU time, from what the graphics driver reports; when it reports nothing, the cell says Unsupported.' }
  }
  var ORDER = ['overview', 'cpu', 'memory', 'energy', 'disk', 'network', 'gpu']

  function rnd() { return Math.random() }
  function tick(dt) {
    PROCS.forEach(function (p) {
      var j = function (v, spread) { return v === null ? null : Math.max(0, v * (1 - spread + rnd() * spread * 2)) }
      p.cpu = j(p.base.cpu, 0.3)
      p.gpu = p.base.gpu ? j(p.base.gpu, 0.35) : 0
      p.energy = j(p.base.energy, 0.25)
      p.wake = Math.round(j(p.base.wake, 0.4))
      p.dR = j(p.base.dR, 0.6); p.dW = j(p.base.dW, 0.6)
      p.nS = j(p.base.nS, 0.6); p.nR = j(p.base.nR, 0.6)
      p.cpuTime += p.cpu / 100 * dt
      p.gpuTime += p.gpu / 100 * dt
      if (p.dRT !== null) { p.dRT += p.dR * dt; p.dWT += p.dW * dt }
      p.nST += p.nS * dt; p.nRT += p.nR * dt
      p.pS += Math.round(p.nS * dt / 900); p.pR += Math.round(p.nR * dt / 1100)
    })
  }

  function icon(p) {
    if (p.c === 'ring') return '<img class="ico-app" src="img/icon-small.png" width="20" height="20" alt="">'
    return '<i class="ico" style="--c:' + p.c + '"></i>'
  }

  function setupLensTable() {
    var section = document.getElementById('table')
    if (!section) return
    var table = section.querySelector('.ltable')
    var thead = table.querySelector('thead')
    var tbody = table.querySelector('tbody')
    var tabs = Array.prototype.slice.call(section.querySelectorAll('[role="tab"]'))
    var desc = section.querySelector('.lens-desc')
    var lens = 'overview'
    var sorts = {}
    ORDER.forEach(function (k) { sorts[k] = { key: LENSES[k].sort, desc: true } })
    var rowEls = {}
    var interacted = false

    function sortValue(col, p) {
      var c = COLS[col]
      if (c.sortv) return c.sortv(p)
      if (col === 'name') return p.name.toLowerCase()
      var v = c.get(p)
      return v === null || v === undefined ? -Infinity : v
    }
    function sorted() {
      var s = sorts[lens]
      return PROCS.slice().sort(function (a, b) {
        var x = sortValue(s.key, a), y = sortValue(s.key, b)
        var r = typeof x === 'string' ? x.localeCompare(y) : x - y
        if (r === 0) r = a.pid - b.pid
        return s.desc ? -r : r
      })
    }
    function cellHTML(col, p) {
      var c = COLS[col]
      if (col === 'name') return '<span class="nm">' + icon(p) + '<span>' + p.name + '</span></span>'
      var v = c.get(p)
      if (v === null) return '<span class="dim" title="' + t('无权限', 'No permission') + '">' + LOCK + '</span>'
      if (v === undefined) return '<span class="dim">—</span>'
      var s = c.fmt ? c.fmt(v) : v
      return c.port ? '<span class="port">' + s + '</span>' : s
    }
    function head() {
      var s = sorts[lens]
      var cols = LENSES[lens].cols
      thead.innerHTML = '<tr>' + cols.map(function (col) {
        var c = COLS[col]
        var on = s.key === col
        var aria = on ? (s.desc ? 'descending' : 'ascending') : 'none'
        return '<th scope="col" class="' + (c.text ? 'tx' : 'nu') + '" aria-sort="' + aria + '"><button type="button" data-col="' + col + '">' + t(c.zh, c.en) + (on ? '<i class="arr' + (s.desc ? '' : ' up') + '" aria-hidden="true"></i>' : '') + '</button></th>'
      }).join('') + '</tr>'
    }
    function rows(animate) {
      var cols = LENSES[lens].cols
      var list = sorted()
      var first = {}
      if (animate && !reduce.matches) {
        Object.keys(rowEls).forEach(function (k) { first[k] = rowEls[k].getBoundingClientRect().top })
      }
      list.forEach(function (p) {
        var tr = rowEls[p.name]
        if (!tr) {
          tr = document.createElement('tr')
          rowEls[p.name] = tr
        }
        if (tr.childElementCount !== cols.length || tr.getAttribute('data-lens') !== lens) {
          tr.setAttribute('data-lens', lens)
          tr.innerHTML = cols.map(function (col) { return '<td class="' + (COLS[col].text ? 'tx' : 'nu') + '"></td>' }).join('')
        }
        cols.forEach(function (col, i) {
          var html = cellHTML(col, p)
          var td = tr.children[i]
          if (td.__h !== html) { td.innerHTML = html; td.__h = html }
        })
        tbody.appendChild(tr)
      })
      if (animate && !reduce.matches) {
        list.forEach(function (p) {
          var tr = rowEls[p.name]
          var dy = (first[p.name] || 0) - tr.getBoundingClientRect().top
          if (!first[p.name] || Math.abs(dy) < 1) return
          tr.style.transition = 'none'
          tr.style.transform = 'translateY(' + dy + 'px)'
          requestAnimationFrame(function () {
            requestAnimationFrame(function () {
              tr.style.transition = 'transform 700ms cubic-bezier(.2,.8,.2,1)'
              tr.style.transform = ''
            })
          })
        })
      }
    }
    function setLens(k, focus) {
      lens = k
      tabs.forEach(function (b) {
        var on = b.getAttribute('data-lens') === k
        b.setAttribute('aria-selected', String(on))
        b.tabIndex = on ? 0 : -1
        if (on && focus) b.focus()
      })
      table.setAttribute('aria-labelledby', 'lens-' + k)
      desc.replaceChildren(both(LENSES[k].zh, LENSES[k].en))
      section.style.setProperty('--lc', 'var(--lens-' + k + ')')
      head()
      table.classList.remove('is-swap')
      void table.offsetWidth
      table.classList.add('is-swap')
      rows(false)
    }
    tabs.forEach(function (b, i) {
      b.addEventListener('click', function () { interacted = true; setLens(b.getAttribute('data-lens')) })
      b.addEventListener('keydown', function (e) {
        var d = { ArrowRight: 1, ArrowLeft: -1, Home: -99, End: 99 }[e.key]
        if (d === undefined) return
        e.preventDefault()
        interacted = true
        var j = clamp(d === -99 ? 0 : d === 99 ? tabs.length - 1 : (i + d + tabs.length) % tabs.length, 0, tabs.length - 1)
        setLens(tabs[j].getAttribute('data-lens'), true)
      })
    })
    thead.addEventListener('click', function (e) {
      var btn = e.target.closest('button[data-col]')
      if (!btn) return
      interacted = true
      var col = btn.getAttribute('data-col')
      var s = sorts[lens]
      if (s.key === col) s.desc = !s.desc
      else { s.key = col; s.desc = !COLS[col].text || col === 'ports' }
      head()
      rows(true)
      var nb = thead.querySelector('button[data-col="' + col + '"]')
      if (nb) nb.focus()
    })
    section.addEventListener('pointerdown', function () { interacted = true })

    // 看得见时每 2 秒刷新一次；没人动的时候，每隔几秒自己换一个透镜。
    var timer = null, beats = 0
    function beat() {
      tick(2)
      rows(true)
      beats += 1
      if (!interacted && !reduce.matches && beats % 3 === 0) {
        var i = ORDER.indexOf(lens)
        setLens(ORDER[(i + 1) % ORDER.length])
      }
    }
    whileVisible(section, function () { if (!timer) timer = setInterval(beat, 2000) }, function () { clearInterval(timer); timer = null })
    RV.onLang(function () { setLens(lens) })
    setLens('overview')
  }

  /* =====================================================================
     3. 功能演示
     ===================================================================== */

  function setupExtras() {
    var section = document.getElementById('extras')
    if (!section) return
    var items = Array.prototype.slice.call(section.querySelectorAll('.x-item'))
    var stageQuery = window.matchMedia('(min-width: 901px)')
    var active = -1

    function activate(k) {
      if (k === active) return
      active = k
      items.forEach(function (it, j) {
        var on = j === k
        it.classList.toggle('is-active', on)
        var demo = it.querySelector('.x-demo')
        if (section.classList.contains('is-stage')) {
          if (on) demo.removeAttribute('inert'); else demo.setAttribute('inert', '')
        }
      })
    }
    function setMode() {
      var stage = stageQuery.matches
      section.classList.toggle('is-stage', stage)
      items.forEach(function (it) { it.querySelector('.x-demo').removeAttribute('inert') })
      var k = active; active = -1
      activate(Math.max(0, k))
    }
    if ('IntersectionObserver' in window) {
      var io = new IntersectionObserver(function (es) {
        es.forEach(function (e) { if (e.isIntersecting) activate(items.indexOf(e.target.closest('.x-item'))) })
      }, { rootMargin: '-48% 0px -48% 0px' })
      items.forEach(function (it) { io.observe(it.querySelector('.x-text')) })
      var io2 = new IntersectionObserver(function (es) {
        es.forEach(function (e) { if (e.isIntersecting) { e.target.classList.add('is-in'); io2.unobserve(e.target) } })
      }, { rootMargin: '0px 0px -10% 0px' })
      items.forEach(function (it) { io2.observe(it) })
    } else items.forEach(function (it) { it.classList.add('is-in') })
    stageQuery.addEventListener('change', setMode)
    setMode()

    var demo = function (key) { return section.querySelector('[data-demo="' + key + '"]') }
    demoPorts(demo('ports'))
    demoFans(demo('fans'))
    demoStartup(demo('startup'))
    demoServices(demo('services'))
    demoHistory(demo('history'))
    demoUsers(demo('users'))
    demoNice(demo('nice'))
    demoRunTask(demo('runtask'))
    demoAlerts(demo('alerts'))
    demoCSV(demo('csv'))
    demoMenuBar(demo('menubar'))
    demoGroups(demo('groups'))
    demoTrend(demo('trend'))
  }

  function demoPorts(el) {
    if (!el) return
    var q = el.querySelector('.d-q')
    var chips = el.querySelector('.d-chips')
    var rows = el.querySelectorAll('.t-row')
    function apply(v) {
      q.textContent = v
      rows.forEach(function (r) {
        var m = (r.getAttribute('data-m') || '').split(' ')
        var hit = m.indexOf(v) >= 0
        r.classList.toggle('is-sel', hit)
        r.classList.toggle('is-out', !hit)
      })
    }
    chips.addEventListener('click', function (e) {
      var b = e.target.closest('button'); if (!b) return
      pressOnly(chips, b); apply(b.getAttribute('data-q'))
    })
    apply(':3000')
  }

  function demoFans(el) {
    if (!el) return
    var segEl = el.querySelector('.seg-ui')
    var range = el.querySelector('input[type="range"]')
    var fans = Array.prototype.slice.call(el.querySelectorAll('.d-fan'))
    var mode = 'auto'
    var shown = [1840, 1790], target = [1840, 1790]
    function setTargets() {
      if (mode === 'auto') { target = [1800 + Math.round(rnd() * 160), 1760 + Math.round(rnd() * 160)] }
      else if (mode === 'fixed') { var v = Number(range.value); target = [v, v - 40] }
      else target = [5800, 5800]
    }
    function draw() {
      fans.forEach(function (f, i) {
        shown[i] += (target[i] - shown[i]) * 0.18
        f.querySelector('.rpm').textContent = fmtInt(Math.round(shown[i] / 10) * 10)
        f.style.setProperty('--spin', (2.6 * 1200 / Math.max(600, shown[i])).toFixed(3) + 's')
      })
    }
    segEl.addEventListener('click', function (e) {
      var b = e.target.closest('button'); if (!b) return
      pressOnly(segEl, b); mode = b.getAttribute('data-v')
      range.disabled = mode !== 'fixed'
      setTargets()
    })
    range.addEventListener('input', function () { if (mode === 'fixed') setTargets() })
    var timer = null, n = 0
    whileVisible(el, function () {
      if (timer) return
      timer = setInterval(function () { if (!live(el)) return; n++; if (mode === 'auto' && n % 20 === 0) setTargets(); draw() }, 100)
    }, function () { clearInterval(timer); timer = null })
    draw()
  }

  function demoStartup(el) {
    if (!el) return
    var tip = el.querySelector('.d-tip')
    var sw = el.querySelector('.switch-ui')
    sw.addEventListener('click', function () { sw.setAttribute('aria-checked', String(sw.getAttribute('aria-checked') !== 'true')) })
    el.querySelectorAll('.locked').forEach(function (b) {
      b.addEventListener('click', function () {
        var row = b.closest('.s-row')
        row.classList.remove('is-shake'); void row.offsetWidth; row.classList.add('is-shake')
        tip.replaceChildren(both('只读：Runvitra 不改别的程序的启动设置。', 'Read-only: Runvitra leaves other apps’ login settings alone.'))
      })
    })
  }

  function demoServices(el) {
    if (!el) return
    var segs = el.querySelectorAll('.seg-ui')
    var scope = 'user', state = 'all'
    function apply() {
      el.querySelectorAll('.v-row').forEach(function (r) {
        var show = r.getAttribute('data-scope') === scope && (state === 'all' || r.getAttribute('data-run') === '1')
        r.hidden = !show
      })
    }
    segs[0].addEventListener('click', function (e) { var b = e.target.closest('button'); if (!b) return; pressOnly(segs[0], b); scope = b.getAttribute('data-v'); apply() })
    segs[1].addEventListener('click', function (e) { var b = e.target.closest('button'); if (!b) return; pressOnly(segs[1], b); state = b.getAttribute('data-v'); apply() })
    apply()
  }

  function demoHistory(el) {
    if (!el) return
    var segEl = el.querySelector('.seg-ui')
    var DATA = {
      '1h': { v: [251, 188, 72, 30], hours: 1 },
      '24h': { v: [4324, 2911, 1215, 402], hours: 24 },
      '7d': { v: [21880, 16410, 9020, 3120], hours: 24 }
    }
    var hoursEl = el.querySelectorAll('.d-hours i')
    var rows = el.querySelectorAll('.h-row')
    function apply(k) {
      var d = DATA[k], max = Math.max.apply(null, d.v)
      rows.forEach(function (r, i) {
        r.querySelector('.bar i').style.transform = 'scaleX(' + (d.v[i] / max).toFixed(3) + ')'
        r.querySelector('.num').textContent = fmtTime(d.v[i])
      })
      hoursEl.forEach(function (h, i) {
        var seed = Math.sin((i + 1) * (k === '1h' ? 3.1 : k === '24h' ? 7.7 : 11.3)) * 0.5 + 0.5
        var on = i >= 24 - (k === '1h' ? 1 : 24)
        var day = k === '24h' ? (i > 7 && i < 23 ? 1 : 0.25) : 1
        h.style.transform = 'scaleY(' + (on ? Math.max(0.08, seed * day) : 0.04).toFixed(3) + ')'
      })
    }
    segEl.addEventListener('click', function (e) { var b = e.target.closest('button'); if (!b) return; pressOnly(segEl, b); apply(b.getAttribute('data-v')) })
    apply('24h')
  }

  function demoUsers(el) {
    if (!el) return
    el.querySelectorAll('.u-row').forEach(function (b) {
      b.addEventListener('click', function () {
        var open = b.getAttribute('aria-expanded') !== 'true'
        b.setAttribute('aria-expanded', String(open))
        b.nextElementSibling.hidden = !open
      })
    })
  }

  function demoNice(el) {
    if (!el) return
    var segEl = el.querySelector('.seg-ui')
    var STATES = { '0': [92, 41], '10': [61, 78], '20': [34, 96] }
    function apply(v) {
      var s = STATES[v]
      el.querySelector('.p1').style.transform = 'scaleX(' + (s[0] / 100) + ')'
      el.querySelector('.p2').style.transform = 'scaleX(' + (s[1] / 100) + ')'
      el.querySelector('.v1').textContent = s[0] + '%'
      el.querySelector('.v2').textContent = s[1] + '%'
      el.querySelector('.d-nice-v b').textContent = v
    }
    segEl.addEventListener('click', function (e) { var b = e.target.closest('button'); if (!b) return; pressOnly(segEl, b); apply(b.getAttribute('data-v')) })
    apply('0')
  }

  function demoRunTask(el) {
    if (!el) return
    var args = el.querySelector('.d-args')
    var input = el.querySelector('input')
    var code = el.querySelector('.d-argv code')
    function list() { return Array.prototype.map.call(args.querySelectorAll('span'), function (s) { return s.textContent }) }
    function render() {
      code.textContent = 'argv = ' + JSON.stringify(['/usr/bin/python3'].concat(list()))
    }
    function add(v) {
      v = v.trim()
      if (!v || args.childElementCount >= 7) return
      var s = document.createElement('span'); s.textContent = v; s.className = 'is-new'
      args.appendChild(s); render()
    }
    args.addEventListener('click', function (e) {
      var s = e.target.closest('span'); if (!s) return
      s.remove(); render()
    })
    input.addEventListener('keydown', function (e) {
      if (e.key !== 'Enter') return
      e.preventDefault(); add(input.value); input.value = ''
    })
    el.querySelector('.d-chips').addEventListener('click', function (e) { var b = e.target.closest('button'); if (b) add(b.getAttribute('data-arg')) })
    render()
  }

  function demoAlerts(el) {
    if (!el) return
    var path = el.querySelector('.ln')
    var countEl = el.querySelector('.d-timer b')
    var note = el.querySelector('.d-note')
    var pts = [], over = 0, cool = 0, phase = 0
    for (var i = 0; i < 60; i++) pts.push(30 + rnd() * 25)
    function next() {
      phase++
      var cycle = phase % 140
      var v
      if (cycle < 30) v = 28 + rnd() * 30 + (cycle === 12 ? 52 : 0)       // 一闪而过的高峰
      else if (cycle < 110) v = 84 + rnd() * 12                             // 一直偏高
      else v = 30 + rnd() * 20
      pts.push(clamp(v, 0, 100)); pts.shift()
      over = v > 80 ? over + 1 : 0
      var secs = Math.min(60, Math.round(over * 1.2))
      countEl.textContent = String(secs)
      if (secs >= 60 && !cool) { note.classList.add('is-on'); cool = 40 }
      if (cool) { cool--; if (!cool) note.classList.remove('is-on') }
      path.setAttribute('d', 'M' + pts.map(function (p, i) { return (i * 300 / 59).toFixed(1) + ' ' + (120 - p * 1.1).toFixed(1) }).join(' L'))
    }
    if (reduce.matches) {
      for (var k = 0; k < 100; k++) next()
      note.classList.add('is-on'); countEl.textContent = '60'
      return
    }
    var timer = null
    whileVisible(el, function () { if (!timer) timer = setInterval(function () { if (live(el)) next() }, 120) }, function () { clearInterval(timer); timer = null })
    next()
  }

  function csvText() {
    var cols = [['name', '名称', 'Name'], ['pid', 'PID', 'PID'], ['user', '用户', 'User'], ['cpu', 'CPU %', 'CPU %'], ['mem', '内存（字节）', 'Memory (bytes)'], ['real', '实际内存（字节）', 'Real memory (bytes)'], ['dR', '读取（字节/秒）', 'Read (bytes/s)'], ['dW', '写入（字节/秒）', 'Written (bytes/s)'], ['nST', '发送（字节）', 'Sent (bytes)'], ['nRT', '接收（字节）', 'Received (bytes)'], ['gpu', 'GPU %', 'GPU %'], ['ports', '端口', 'Ports']]
    var esc = function (v) { v = String(v); return /[",\n]/.test(v) ? '"' + v.replace(/"/g, '""') + '"' : v }
    var lines = [cols.map(function (c) { return esc(t(c[1], c[2])) }).join(',')]
    PROCS.forEach(function (p) {
      lines.push(cols.map(function (c) {
        var v = p[c[0]]
        if (c[0] === 'ports') return v === null ? t('无权限', 'no permission') : esc(v.join(' '))
        if (v === null) return t('无权限', 'no permission')
        if (typeof v === 'number') return c[0] === 'cpu' || c[0] === 'gpu' ? v.toFixed(1) : Math.round(v)
        return esc(v)
      }).join(','))
    })
    return lines.join('\n') + '\n'
  }
  function demoCSV(el) {
    if (!el) return
    var code = el.querySelector('.d-csv code')
    function preview() { code.textContent = csvText().split('\n').slice(0, 6).join('\n') + '\n…' }
    el.querySelector('.d-dl').addEventListener('click', function () {
      var blob = new Blob(['﻿' + csvText()], { type: 'text/csv;charset=utf-8' })
      var a = document.createElement('a')
      a.href = URL.createObjectURL(blob)
      a.download = t('Runvitra-示例进程.csv', 'Runvitra-sample-processes.csv')
      document.body.appendChild(a); a.click(); a.remove()
      setTimeout(function () { URL.revokeObjectURL(a.href) }, 1000)
    })
    RV.onLang(preview)
    preview()
  }

  function demoMenuBar(el) {
    if (!el) return
    var item = el.querySelector('.mb-item')
    var panel = el.querySelector('.d-panel')
    var segEl = el.querySelector('.seg-ui')
    item.addEventListener('click', function () {
      var open = item.getAttribute('aria-expanded') !== 'true'
      item.setAttribute('aria-expanded', String(open))
      panel.hidden = !open
    })
    function style(v) { item.setAttribute('data-style', v) }
    segEl.addEventListener('click', function (e) { var b = e.target.closest('button'); if (!b) return; pressOnly(segEl, b); style(b.getAttribute('data-v')) })
    style('cpu')
    var cpu = el.querySelector('.mb-cpu'), mem = el.querySelector('.mb-mem')
    var bars = el.querySelectorAll('.spark i')
    var timer = null
    whileVisible(el, function () {
      if (timer || reduce.matches) return
      timer = setInterval(function () {
        if (!live(el)) return
        var v = 8 + Math.round(rnd() * 14)
        cpu.textContent = v + '%'
        mem.textContent = (66 + Math.round(rnd() * 2)) + '%'
        for (var i = 0; i < bars.length - 1; i++) bars[i].style.setProperty('--h', bars[i + 1].style.getPropertyValue('--h') || '0.4')
        bars[bars.length - 1].style.setProperty('--h', (v / 30).toFixed(2))
      }, 1500)
    }, function () { clearInterval(timer); timer = null })
  }

  function demoGroups(el) {
    if (!el) return
    var segEl = el.querySelector('.seg-ui')
    var list = el.querySelector('.d-groups')
    var P = {
      Safari: ['#2f8cff', 3.4], Xcode: ['#3d7bf5', 5.6], Music: ['#fa4a64', 0.9],
      node: ['#3b8f4a', 2.1], postgres: ['#336791', 0.3],
      WindowServer: ['#2b3354', 4.1], kernel_task: ['#2b3354', 3.1], launchd: ['#2b3354', 0.1], zsh: ['#2b2f3a', 0.0]
    }
    function row(name, depth, extra) {
      return '<p class="t-row' + (depth ? ' l' + depth : '') + '"><i class="ico" style="--c:' + P[name][0] + '"></i><span>' + name + '</span><span class="num">' + P[name][1].toFixed(1) + '%</span>' + (extra || '') + '</p>'
    }
    function sec(zh, en, n) { return '<p class="f-sec">' + t(zh, en) + ' · ' + n + '</p>' }
    var VIEWS = {
      grouped: function () { return sec('应用', 'Apps', 3) + row('Xcode') + row('Safari') + row('Music') + sec('后台进程', 'Background processes', 2) + row('node') + row('postgres') + sec('macOS 系统进程', 'macOS system processes', 2) + row('WindowServer') + row('kernel_task') },
      flat: function () { return ['Xcode', 'WindowServer', 'Safari', 'kernel_task', 'node', 'Music', 'postgres'].map(function (n) { return row(n) }).join('') },
      tree: function () { return row('kernel_task') + row('launchd') + row('WindowServer', 1) + row('Xcode', 1) + row('Safari', 1) + row('zsh', 1) + row('node', 2) + row('postgres', 1) }
    }
    var view = 'grouped'
    function apply(v, animate) {
      view = v
      list.innerHTML = VIEWS[v]()
      if (animate && !reduce.matches) {
        list.querySelectorAll('p').forEach(function (p, i) { p.style.animationDelay = (i * 35) + 'ms'; p.classList.add('is-in') })
      }
    }
    segEl.addEventListener('click', function (e) { var b = e.target.closest('button'); if (!b) return; pressOnly(segEl, b); apply(b.getAttribute('data-v'), true) })
    RV.onLang(function () { apply(view, false) })
    apply('grouped', false)
  }

  function demoTrend(el) {
    if (!el) return
    var rows = Array.prototype.slice.call(el.querySelectorAll('.g-row')).map(function (r) {
      var base = Number(r.getAttribute('data-base'))
      var pts = []
      for (var i = 0; i < 30; i++) pts.push(base * (0.6 + rnd() * 0.8))
      return { el: r, base: base, pts: pts, line: r.querySelector('polyline'), num: r.querySelector('.num') }
    })
    function draw() {
      rows.forEach(function (r) {
        var max = Math.max(r.base * 1.6, 1)
        r.line.setAttribute('points', r.pts.map(function (v, i) { return (i * 120 / 29).toFixed(1) + ',' + (22 - v / max * 20).toFixed(1) }).join(' '))
        r.num.textContent = r.pts[r.pts.length - 1].toFixed(1) + '%'
      })
    }
    function step() {
      rows.forEach(function (r) {
        var last = r.pts[r.pts.length - 1]
        r.pts.push(clamp(last + (r.base - last) * 0.3 + (rnd() - 0.5) * r.base * 0.7, 0, r.base * 1.6))
        r.pts.shift()
      })
      draw()
    }
    draw()
    if (reduce.matches) return
    var timer = null
    whileVisible(el, function () { if (!timer) timer = setInterval(function () { if (live(el)) step() }, 1000) }, function () { clearInterval(timer); timer = null })
  }

  /* ---------------- 特色：读到哪一行，哪一行亮，行里的小界面动起来 ----------------
     离屏幕中线最近的一行亮起；鼠标指到哪一行就先亮哪一行。没有脚本时六行都亮，小界面停在最后一帧。 */
  function setupHighlights() {
    var list = document.getElementById('hl')
    if (!list) return
    var lines = [].slice.call(list.querySelectorAll('.hl-line'))
    var lit = -1, hover = -1, raf = 0, run = 0
    var shots = [].slice.call(document.querySelectorAll('.hl-base img'))
    var copies = [].slice.call(document.querySelectorAll('.hl-native img, .hl-cap > span'))
    // 放大镜在窗口原图上的落点（原图像素，1180 × 677）
    var FOCUS = { ports: [790, 205], gpu: [870, 240], fans: [340, 545], menubar: [885, 150], services: [600, 205], history: [375, 140] }
    var view = document.getElementById('hl-view')
    var loupe = view && view.querySelector('.hl-loupe')
    var native = view && view.querySelector('.hl-native')
    var NW = 1180, NH = 677, key = 'ports', vw = 0, vh = 0, d = 0, sc = 1, following = false
    // 跟着鼠标时整只放大镜留在窗口里；停在某一行的落点时，可以探出窗口上下边缘一点
    function place(x, y, loose) {
      if (!vw) return
      var r = d / 2, out = loose ? r * 0.42 : 0
      x = Math.min(Math.max(x, r), vw - r)
      y = Math.min(Math.max(y, r - out), vh - r + out)
      var g = d * 0.94
      loupe.style.transform = 'translate(' + (x - r).toFixed(1) + 'px,' + (y - r).toFixed(1) + 'px)'
      native.style.transform = 'translate(' + (g / 2 - x / sc).toFixed(1) + 'px,' + (g / 2 - y / sc).toFixed(1) + 'px)'
    }
    function toFocus() { var f = FOCUS[key]; place(f[0] * sc, f[1] * sc, true) }
    function measure() {
      if (!view) return
      var b = view.getBoundingClientRect()
      if (!b.width) return
      vw = b.width; vh = b.width * NH / NW; sc = vw / NW
      d = Math.round(Math.min(Math.max(vw * 0.34, 150), 232))
      loupe.style.setProperty('--d', d + 'px')
      view.classList.add('is-still')
      toFocus()
      void loupe.offsetWidth
      view.classList.remove('is-still')
      view.classList.add('is-ready')
    }
    function show(k) {
      key = k
      shots.forEach(function (im) {
        var on = im.getAttribute('data-k') === k
        im.classList.toggle('is-on', on)
        if (on) im.removeAttribute('aria-hidden'); else im.setAttribute('aria-hidden', 'true')
      })
      copies.forEach(function (el) { el.classList.toggle('is-on', el.getAttribute('data-k') === k) })
      if (!following) toFocus()
    }
    if (view) {
      // 鼠标在窗口上时，放大镜跟着走；离开就回到这一行要看的地方
      view.addEventListener('pointermove', function (e) {
        if (e.pointerType !== 'mouse' || !vw) return
        var b = view.getBoundingClientRect()
        following = true
        view.classList.add('is-follow')
        place(e.clientX - b.left, e.clientY - b.top)
      })
      view.addEventListener('pointerleave', function () {
        if (!following) return
        following = false
        view.classList.remove('is-follow')
        toFocus()
      })
      addEventListener('resize', measure)
      if (window.ResizeObserver) new ResizeObserver(measure).observe(view)
      measure()
    }
    // 离开一行时，小界面停在最后一帧（搜索框里留着 :3000 和结果）
    function rest(el) {
      if (el.getAttribute('data-hl') !== 'ports') return
      el.querySelector('.chip-q').textContent = ':3000'
      el.querySelector('.chip-search').classList.add('is-hit')
    }
    function later(my, ms, fn) { setTimeout(function () { if (my === run) fn() }, ms) }
    var players = {
      ports: function (el, my) {
        var q = el.querySelector('.chip-q'), chip = el.querySelector('.chip-search')
        var text = ':3000'
        function loop() {
          chip.classList.remove('is-hit')
          q.textContent = ''
          for (var k = 1; k <= text.length; k++) (function (k) { later(my, 260 + k * 120, function () { q.textContent = text.slice(0, k) }) })(k)
          later(my, 260 + text.length * 120 + 320, function () { chip.classList.add('is-hit') })
          later(my, 4200, loop)
        }
        loop()
      },
      gpu: function (el, my) {
        var n = el.querySelector('.chip-num')
        ;(function tick() { n.textContent = (12 + rnd() * 10).toFixed(1) + '%'; later(my, 900, tick) })()
      },
      fans: function (el, my) {
        var n = el.querySelector('.chip-num'), from = 1200, to = 1840, t0 = performance.now()
        ;(function ramp() {
          var k = Math.min(1, (performance.now() - t0) / 1600)
          var v = from + (to - from) * (1 - Math.pow(1 - k, 3))
          n.textContent = Math.round(v).toLocaleString('en-US')
          if (k < 1) later(my, 40, ramp)
          else (function wobble() { n.textContent = Math.round(to + (rnd() - 0.5) * 40).toLocaleString('en-US'); later(my, 1100, wobble) })()
        })()
      },
      menubar: function (el, my) {
        var n = el.querySelector('.chip-num')
        ;(function tick() { n.textContent = Math.round(8 + rnd() * 12) + '%'; later(my, 1000, tick) })()
      }
    }
    function set(i) {
      if (i === lit) return
      if (lit >= 0) { lines[lit].classList.remove('is-lit'); rest(lines[lit]) }
      lit = i
      run++
      if (lit < 0) return
      var el = lines[lit]
      el.classList.add('is-lit')
      show(el.getAttribute('data-hl'))
      var play = players[el.getAttribute('data-hl')]
      if (play && !reduce.matches) play(el, run)
    }
    function fromScroll() {
      if (hover >= 0) return
      var box = list.getBoundingClientRect()
      if (box.bottom < 0 || box.top > innerHeight) { set(-1); return }
      var mid = innerHeight * 0.5, best = 0, bd = Infinity
      lines.forEach(function (r, i) {
        var b = r.getBoundingClientRect()
        var d = Math.abs(b.top + b.height / 2 - mid)
        if (d < bd) { bd = d; best = i }
      })
      set(best)
    }
    function onScroll() { if (!raf) raf = requestAnimationFrame(function () { raf = 0; fromScroll() }) }
    lines.forEach(function (r, i) {
      r.addEventListener('pointerenter', function (e) { if (e.pointerType === 'mouse') { hover = i; set(i) } })
      r.addEventListener('focus', function () { set(i) })
      // GPU 那一行跳到透镜表时，顺手切到 GPU 透镜
      if (r.getAttribute('data-hl') === 'gpu') r.addEventListener('click', function () {
        var tab = document.getElementById('lens-gpu')
        if (tab) setTimeout(function () { tab.click() }, 500)
      })
    })
    list.addEventListener('pointerleave', function () { hover = -1; fromScroll() })
    addEventListener('scroll', onScroll, { passive: true })
    addEventListener('resize', onScroll)
    list.classList.add('is-scan')
    lines.forEach(rest)
    show('ports')
    fromScroll()
  }

  setupHighlights()
  setupScene()
  setupLensTable()
  setupExtras()
})()
