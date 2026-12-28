// Notecraft 的 EPUB 渲染页 —— 内核用 foliate-js（paginator + epub + CFI），
// 外层控件仍然是 Flutter（顶栏 / 底栏 / 目录面板 / 设置），这里只负责「把书排出来」
// 与「把几何和位置报上去」。
//
// 分成两个窗格（pane 0 / pane 1），所以拆分视图 = 同一本书排两遍、各自记各自的位置。
//
// 与 Flutter 的协议（方向见每条注释）：
//   Flutter → 这里 : panes{n} | open{name,src} | mode{flow,columns,margin,gap,fontSize,...}
//                    | goto{cfi,pane} | href{href,pane} | next{pane} | prev{pane}
//                    | fraction{value,pane} | scroll{dy,dx,pane}
//                    | toc | location{pane} | rects{id,cfi,pane} | cfiAt{id,x,y,pane} | ping
//   这里 → Flutter : ready | opened{title,author,language,toc}
//                    | relocate{pane,cfi,fraction,page,pages,chapterPage,chapterPages,
//                               label,tocId,href,atStart,atEnd}
//                      page/pages = 全书页码（后台量完才有）；chapterPage/chapterPages = 章内
//                    | layout{pane,paneRect,viewport,page,margin,gap,flow,columns}
//                    | rects{id,ok,rects} | cfiAt{id,ok,cfi} | error{message} | log{message}
//                    | selection{pane,rects,cfi,text,quote} | selectionClear{pane}
//                      （选区上报，见文件下半部分「选区上报」一节；Flutter 用它画浮动工具条）
//
// 坐标约定：rects / cfiAt 的坐标都以**那个窗格自己的左上角**为原点（CSS px）。
// Flutter 那边把窗格在舞台里的位置加上去即可，两边都不用猜对方的布局。
//
// 传输层有两种，由运行环境自动选：
//   - 被 Flutter **web** 版嵌在 iframe 里 → window.parent.postMessage
//   - 被 WebView2 直接加载（桌面 / 移动）→ window.chrome.webview.postMessage
// 两条路的载荷是同一份 JSON，Flutter 侧因此不用分叉。

import './vendor/foliate/view.js'

const boot = document.getElementById('boot')
const panesEl = document.getElementById('panes')

// WebView2 的宿主桥；web 版没有它
const host = window.chrome?.webview ?? null

const send = (msg) => {
  try {
    if (host) host.postMessage(msg)
    else parent.postMessage(msg, '*')
  } catch { /* standalone：没有宿主，只是自己开着看 */ }
}

// 样式由 Flutter 侧下发，默认值只是让独立打开 reader.html 也能看
let style = {
  paper: '#F5F0E8',
  ink: '#1C1917',
  muted: '#57534E',
  link: '#B45309',
  bg: '#FFFDF8',
  fontFamily: '',
  fontSize: 100,      // 百分比，作用在 html 上
  lineHeight: 1.72,
  margin: 26,         // 页面左右留白
  gap: 10,            // 双页之间的缝
  paperW: 420,        // 纸面宽（逻辑 pt，常数）；排版只看它，不看窗格像素
  paperH: 630,        // 纸面高（逻辑 pt，常数）
  flow: 'paginated',  // paginated | scrolled
  columns: 1,         // 1 | 2
  axis: 'row',        // row = 窗格左右并排 | column = 上下叠（水平拆分视图）
  zoom: 1,            // 缩放页面大小（不动排版，transform 放大）
  justify: false,
  hyphenate: false,
}

// 拆分视图里两个窗格各有各的视图（单页 / 双页 / 连续…），所以每个窗格可以叠加
// 自己的一份覆盖。窗格没给就用全局那份。
const styleFor = (pane) => (pane?.style ? { ...style, ...pane.style } : style)

// 纸面尺寸是**常数**，与窗格像素无关 —— 见 applyLayout 顶部。给个下限只是防
// Dart 侧传 0 / NaN 时把版面算成负数；> 100 是因为再小就不可能是张纸了。
const paperOf = (st) => ({
  w: Number(st.paperW) > 100 ? Number(st.paperW) : 420,
  h: Number(st.paperH) > 100 ? Number(st.paperH) : 630,
})

const isDarkColor = (hex) => {
  const m = /^#?([0-9a-f]{6})$/i.exec(String(hex || ''))
  if (!m) return false
  const n = parseInt(m[1], 16)
  const l = 0.2126 * ((n >> 16) & 255) + 0.7152 * ((n >> 8) & 255) + 0.0722 * (n & 255)
  return l < 90
}

// 注入到每一章文档里的样式。刻意不用 body 通配改字号 —— 书里的相对字号要保住。
const cssFor = (s) => `
@namespace epub "http://www.idpf.org/2007/ops";
html { color-scheme: ${isDarkColor(s.paper) ? 'dark' : 'light'}; }
html, body { background: ${s.paper} !important; color: ${s.ink} !important; }
p, li, blockquote, dd, div, section, article, aside, td, th, span, em, strong { color: inherit; }
a:link, a:visited { color: ${s.link} !important; }
p, li, blockquote, dd {
  line-height: ${s.lineHeight};
  text-align: ${s.justify ? 'justify' : 'start'};
  hyphens: ${s.hyphenate ? 'auto' : 'manual'};
  widows: 2; orphans: 2;
}
[align="left"] { text-align: left; }
[align="right"] { text-align: right; }
[align="center"] { text-align: center; }
[align="justify"] { text-align: justify; }
pre { white-space: pre-wrap !important; }
img, svg, image { max-width: 100% !important; }
${s.fontSize && s.fontSize !== 100 ? `html { font-size: ${s.fontSize}% !important; }` : ''}
${s.fontFamily ? `html, body, p, div, span, li, blockquote, td, th, a { font-family: ${s.fontFamily} !important; }` : ''}
`

// 双栏连续：foliate 的 scrolled 只做单栏（body 的 max-width = columnWidth）。
// 要「双栏且连续」，就把它给的那套单栏约束覆盖掉，改成 CSS 多列——
// 内容是自上而下填满第一栏再填第二栏，整体高度随内容增长，滚动仍然连续。
const MULTI_COLUMN_CSS = `
html { column-width: auto !important; column-fill: auto !important; height: auto !important; width: auto !important; }
body { max-width: none !important; margin: 0 !important; }
`

const applyColumnOverride = (pane) => {
  const st = styleFor(pane)
  if (st.flow !== 'scrolled' || st.columns < 2) return
  try {
    for (const { doc } of pane.view?.renderer?.getContents?.() ?? []) {
      let el = doc.getElementById('nc-columns')
      if (!el) { el = doc.createElement('style'); el.id = 'nc-columns'; doc.head.append(el) }
      // 分栏必须落在 body 上，不能落在 html 上：
      //   foliate 的 scrolled() 给 html 设的是 column-width:auto + 左右 padding，
      //   在 html 上再开多栏会把 body 当成「一列的内容」横向摊开
      //   （实测 body 宽 1165 > iframe 828，整章横溢出、只看得见右边一条窄列）。
      //   落在 body 上则是正常的多栏流：列宽 = 容器宽 / 栏数。
      el.textContent = [
        'html { column-width: auto !important; column-count: auto !important;',
        '       column-gap: normal !important; padding: 0 !important; }',
        'body { column-count: ' + st.columns + ' !important; column-width: auto !important;',
        '       column-gap: ' + st.gap + 'px !important; column-fill: balance !important;',
        '       max-width: none !important; margin: 0 !important; }',
        // 书里常带 <p class="pagebreak"> 之类的排版标记，样式是 break-before: column
        // （或用 page-break-before: always 表达同一个意思）。单栏流里这种声明无效，
        // 一旦 body 变成 multicol 容器，它就成了**真实的强制分栏** —— 每遇到一处就把
        // 内容推到下一栏，正文于是从第 3 栏才开始，而视口只有 2 栏宽，看起来就是
        // 「能滚但画面断掉、只剩右边一条窄列」。分栏由我们自己决定，书的分页标记一律中和。
        // 只中和 before/after，保留 break-inside（图片不被栏切断仍然要靠它）。
        'body * { break-before: auto !important; break-after: auto !important;',
        '         page-break-before: auto !important; page-break-after: auto !important; }',
      ].join('\n')
      const root = doc.documentElement
      root.style.setProperty('column-count', 'auto', 'important')
      root.style.setProperty('column-width', 'auto', 'important')
      root.style.setProperty('padding', '0', 'important')
      const body = doc.body
      if (body) {
        body.style.setProperty('column-count', String(st.columns), 'important')
        body.style.setProperty('column-width', 'auto', 'important')
        body.style.setProperty('column-gap', st.gap + 'px', 'important')
        body.style.setProperty('column-fill', 'balance', 'important')
        body.style.setProperty('max-width', 'none', 'important')
      }
    }
  } catch { /* 覆盖失败就退回单栏，不影响阅读 */ }
}

// 图片不许拖。Windows 上 desktop_drop 用 RegisterDragDrop 把窗口注册成 OLE 拖放目标，
// 它的 DragEnter 不查数据类型（desktop_drop_plugin.cpp:179 只看坐标），于是网页里
// 拖动一张图，宿主的「松手就打开这本书」整屏提示就会误弹。HTML5 的 draggable 是源头：
// 禁掉它，拖拽根本进不到 OLE，也就不会触发宿主。
const NO_IMAGE_DRAG_CSS =
  'img { -webkit-user-drag: none !important; user-drag: none !important; }'

// 已经挂过 dragstart 的文档。WeakSet 而不是 style 标记：不清 DOM、卸载即回收。
const noDragBound = new WeakSet()

// 光禁 img 不够：在 Chromium 里拖动**选中的文字**同样会发起一次 HTML5 拖拽，
// 那次也会进 OLE、也会误弹宿主提示。所以直接把整份文档的 dragstart 掐掉 ——
// 书里的内容本来就不该被拖出阅读区（要引用走批注卡 / freespace 的引用通道）。
const applyNoImageDrag = (doc) => {
  if (!doc?.head) return
  if (!doc.getElementById('nc-no-image-drag')) {
    const el = doc.createElement('style')
    el.id = 'nc-no-image-drag'
    el.textContent = NO_IMAGE_DRAG_CSS
    doc.head.append(el)
  }
  for (const img of doc.querySelectorAll?.('img') ?? []) {
    img.setAttribute('draggable', 'false')
  }
  if (noDragBound.has(doc)) return
  noDragBound.add(doc)
  doc.addEventListener('dragstart', (e) => e.preventDefault(), true)
}

// 网页里不再画自己的滚动条：右缘那一条由 Flutter 舞台层画、跟着阅读进度走，
// 网页再冒一条就是用户要消掉的「两个滚动条」。**只隐藏滚动条本身，不动 overflow**：
// 连续滚动（singleScroll / spreadScroll）能滚，靠的正是 .viewport（reader.html）
// 与 shadow 里 #container 的 overflow:auto（paginator.js:511-515，
// :host([flow="scrolled"]) #container）。
//
// foliate 的滚动容器关在 shadow root 里（reader.html 顶部把 attachShadow 改成了 open），
// light DOM 的样式进不去，所以照 applyColumnOverride / patchPaginator 的做法，
// 往 shadowRoot 与每份内容文档各注入一条同内容 <style>。挂在 applyStyles 里调用：
// 它是唯一的样式收敛口，load（每换一章一次）、mode 变更、首次 open 都会走到。
const HIDE_SCROLLBAR_CSS = [
  // **1. 经典滚动条：宽度归零 + 不显示。**
  '::-webkit-scrollbar { width: 0 !important; height: 0 !important; display: none !important; }',
  '::-webkit-scrollbar-thumb, ::-webkit-scrollbar-track { display: none !important; background: transparent !important; }',
  // 用 * 而不是列 #id：不靠猜 foliate 的容器 id（#view 只是它的私有字段，不是元素），
  // 谁 overflow:auto 都不再冒滚动条，foliate 升版换了 id 也不用跟着改。
  '* { scrollbar-width: none !important; -ms-overflow-style: none !important; }',
  // **2. Chromium 的「覆盖式滚动条」（Windows 上悬停/滚动才浮现、半透明、
  //    无轨道）不吃上面两条** —— 它由合成器画，只有把滚动容器的滚动条槽
  //    一起去掉才会消失。这两条只影响**滚动条槽**，不影响 overflow 本身：
  //    内容照常可滚（我们从来不靠它滚，翻页/滚动都是 Flutter 侧驱动）。
  'html, body { scrollbar-gutter: auto !important; }',
  'html::-webkit-scrollbar, body::-webkit-scrollbar { width: 0 !important; }',
  // 3. 视口整体不允许冒出滚动条：显式 hidden 覆盖 overlay 行为。
  //    注意只作用于根元素；foliate 内部容器的 overflow 不动，排版与拖动选择不受影响。
  'html { overflow: hidden !important; }',
].join('\n')

const applyScrollbarHide = (pane) => {
  const r = pane?.view?.renderer
  if (!r) return
  try {
    const sr = r.shadowRoot
    if (sr && !sr.querySelector?.('#nc-hide-scrollbar')) {
      const el = document.createElement('style')
      el.id = 'nc-hide-scrollbar'
      el.textContent = HIDE_SCROLLBAR_CSS
      sr.append(el)
    }
  } catch { /* 注不进去只是 shadow 里多一条滚动条，不影响滚动 */ }
  try {
    for (const { doc } of r.getContents?.() ?? []) {
      applyNoImageDrag(doc)
      if (!doc?.head || doc.getElementById('nc-hide-scrollbar')) continue
      const el = doc.createElement('style')
      el.id = 'nc-hide-scrollbar'
      el.textContent = HIDE_SCROLLBAR_CSS
      doc.head.append(el)
    }
  } catch { /* 同上 */ }
}

const applyBody = (s) => {
  document.body.style.background = s.bg
  // paginator 的 #background（part="filter"）想吃这个变量，见 reader.html 的 ::part 规则
  document.documentElement.style.setProperty('--nc-paper', s.paper)
}

const applyStyles = (pane) => {
  applyBody(styleFor(pane))
  applyScrollbarHide(pane)
  const r = pane?.view?.renderer
  if (!r?.setStyles) return
  const css = cssFor(styleFor(pane))
  r.setStyles(css)
  // 双保险：直接往已加载的文档里塞一份
  try {
    for (const { doc } of r.getContents?.() ?? []) {
      let el = doc.getElementById('nc-style')
      if (!el) { el = doc.createElement('style'); el.id = 'nc-style'; doc.head.append(el) }
      el.textContent = css
    }
  } catch (e) { send({ type: 'log', message: 'applyStyles: ' + e.message }) }
  applyColumnOverride(pane)
}

// foliate 的 paginator 把自己关在 closed shadow 里（reader.html 顶部把 mode 改成了 open）。
// 它默认的行模板是
//     minmax(margin,1fr) / minmax(0, max-block-size) / minmax(margin,1fr)
// 中间那行取的是「内容高度」而不是撑满容器：短章节把页高锁成内容高度，
// 长章节又被 max-block-size（默认 1440px）撑到比窗口还高。改成中间行吃掉剩余空间。
const patchPaginator = (pane) => {
  const sr = pane.view?.renderer?.shadowRoot
  if (!sr) return
  // 早先这里塞过 `#top { grid-template-rows: auto minmax(0,1fr) auto !important }`
  // 来治「短章节把页高锁成内容高度」。那个病真正的病因是 max-block-size 给成了
  // 整个窗口高（foliate 的模板是 margin/页/margin 三行，还要再吃掉上下两个 margin），
  // 现在给的是 h - 2*margin，folio 自己的模板就对了 —— 不必再覆盖它的网格，
  // 覆盖反而会把页边距压成 0，让「页框」和报告给批注层的位置对不上。
  if (!sr.querySelector?.('#nc-shadow-style')) {
    const st = document.createElement('style')
    st.id = 'nc-shadow-style'
    st.textContent = `#container { max-height: 100% !important; }`
    sr.append(st)
  }
}

// 缩放**不在这里做**。
//
// 「缩放页面大小」交给宿主（桌面是 WebView2 的 setZoomFactor，web 是 iframe 的
// CSS zoom）—— 那是浏览器自己的页面缩放，滚动位置、命中测试、文本选择全都
// 跟着一起缩，不需要我们算任何偏移。
//
// 这里曾经试图自己套 transform，证明行不通：foliate 的 paginator 会反复把
// #container 平移回「当前页贴住宿主左上角」，我们再叠一层 transform，两套坐标系
// 就再也对不上 —— 换 CSS zoom、换 grid 居中、换按屏幕坐标算差值，全都表现为
// 「放大后一片空白」或「只看到页的一半」。
// 若以后要在页面内做缩放，先解决这条：**不要与 paginator 的平移抢坐标系**。
//
// 这里只保留一件必要的事：把三层容器撑满窗格。它们是 `position:absolute`
// 且没有内在高度，不显式给尺寸就是 0 高，foliate 的 paginator 会连一章都排不出来
// （表现为整片空白，而不是「排错了」）。
const applyZoom = (pane) => {
  if (!pane?.spacer || !pane?.zoomer) return
  pane.spacer.style.width = '100%'
  pane.spacer.style.height = '100%'
  pane.zoomer.style.width = '100%'
  pane.zoomer.style.height = '100%'
  pane.zoomer.style.transform = 'none'
}

// 把 foliate 的属性按当前模式算好。页高必须显式给 —— 见 patchPaginator 的注释。
//
// **纸面是常数**：版面尺寸只取 style 的 paperW / paperH（逻辑 pt，默认 420×630），
// 这里永远不读窗格的 clientWidth / clientHeight。窗口拉伸、切换拆分视图、放大都不该
// 让整本书重新分页 —— 重排一次，页数、页码、以及所有笔记锚点就跟着窗口漂一次，
// 而 PDF 的页是死的，两种格式的观感与笔记定位就永远对不齐。放大交给外层 WebView2
// 的 zoomFactor 与本控件的逻辑尺寸，不归这里管；除非用户改字号/行距/边距，别重排。
const applyLayout = (pane) => {
  const r = pane.view?.renderer
  if (!r) return
  const st = styleFor(pane)
  // 缩放有它自己的通道（'zoom' 消息），排版参数里那一个只在**还没被单独设过**
  // 时用来做初值 —— 否则每次重排/换视图都会把用户刚放大的页面打回 100%。
  if (typeof st.zoom === 'number' && pane.zoom == null) pane.zoom = st.zoom
  if (typeof pane.zoom !== 'number') pane.zoom = 1
  applyZoom(pane)
  applyRendererLayout(r, st)
}

// foliate 的属性按当前模式算好。可见窗格与后台测量实例（见 measureBookPages）共用
// 这一份 —— 两边必须算得一模一样，否则量出来的页数不是屏幕上看到的页数。
const applyRendererLayout = (r, st) => {
  const { w: paperW, h: paperH } = paperOf(st)
  r.setAttribute('flow', st.flow)
  // foliate 的 --_gap 是「容器宽度的百分比」，不是像素：
  //     gapLen = g / (1 - g) * size      （paginator.js:714）
  // 我们想要固定的像素间距 L，就反解 g = L / (L + size)。
  // 这里的 size 必须是**纸面宽**，不是容器宽：容器宽是 1500 时按它算出来是 14%
  // 的百分比，换算回纸面就成了比例失控的空档，单栏分页宽度也跟着算错。
  const gapPct = st.gap <= 0 ? 0 : (st.gap / (paperW + st.gap)) * 100
  // 注意：gap / margin 这两个属性 foliate 会**原样**塞进 CSS 变量
  // （paginator.js:637 `setProperty('--_' + name, value)`），所以必须带单位：
  //   --_gap: 7%   → calc(var(--_max-width) - var(--_gap)) 才成立
  //   --_margin: 48px → minmax(var(--_margin), 1fr) 才成立
  // 只给数字会让整条 grid-template-columns/rows 变成非法值、被浏览器丢掉。
  r.setAttribute('gap', gapPct.toFixed(3) + '%')
  r.setAttribute('margin', Math.round(st.margin) + 'px')
  // 页高留出上下页边距：foliate 的模板是 margin / 页 / margin 三行，
  // 拿整张纸高去给，整页会比纸高出两个 margin，页框和批注层就对不上。
  r.setAttribute('max-block-size', Math.max(120, Math.round(paperH - 2 * st.margin)) + 'px')
  const n = Math.max(1, Math.min(2, st.columns | 0))
  r.setAttribute('max-column-count', String(n))
  // paginator 的列数 = min(max-column-count, ceil(容器宽 / max-inline-size))，
  // 所以「要几栏」是靠 max-inline-size 逼出来的，不是直接给的。
  // 下限只为防 margin 大得离谱时算出负/近零的栏宽（那会让分页算出天文数字的页数），
  // 按纸面宽取四分之一，跟旧代码那个写死的 220 一样只是护栏，不是尺寸来源。
  const minInline = Math.max(120, Math.round(paperW / 4))
  // 恒为**单页**的正文宽：多栏不是靠把 inline 减半挤出来的，而是靠宿主的
  // CSS 视口已经是「columns 张纸并排」（双页 840×630）。把 inline 减半只会让
  // #container 变成半张纸宽、divisor 永远是 1，双页就退化成一条长列。
  const inline = Math.max(minInline, Math.round(paperW - 2 * st.margin))
  r.setAttribute('max-inline-size', inline + 'px')
  // 窗格的主轴由宿主决定：左右拆分两格并排，上下拆分两格叠起来。
  // #panes 是 flex 容器，默认 row，不改方向的话上下拆分只会得到两格并排 ——
  // 文案写着「上下」、画面却是左右，就是这个 class 没切。
  if (panesEl) panesEl.classList.toggle('is-column', st.axis === 'column')
}

// 报给 Flutter 用的几何：边注带要贴的就是这个框
const reportLayout = (pane) => {
  if (!pane?.view) return
  const st = styleFor(pane)
  const rect = pane.el.getBoundingClientRect()
  const w = Math.max(1, Math.round(rect.width))
  const h = Math.max(1, Math.round(rect.height))
  const margin = st.margin
  // viewport 报**纸面**而不是窗格：版面只按纸面常数排（见 applyLayout），
  // 报窗格尺寸等于告诉 Flutter「书是这么大」，它据此摆的批注层就会跟着窗口漂。
  const { w: paperW, h: paperH } = paperOf(st)
  // 页框要报**实际的列区**，不能拿窗格宽顶替：分页模式下 paginator 会把
  // #container 收窄到 max-inline-size × 栏数并居中，两边留白比 margin 大得多；
  // 批注层按错的位置画，高亮就会整体偏移（用户报的「跳转位置不统一」有一部分是它）。
  const sr = pane.view.renderer?.shadowRoot
  const box = sr?.querySelector?.('#container')?.getBoundingClientRect?.()
  const viewRect = pane.view.renderer?.getBoundingClientRect?.()
  // 兜底（#container 还没排出来时）也只能按纸面算，纸面才是排版空间。
  let pageX = margin
  let pageW = Math.max(1, paperW - 2 * margin)
  if (box && box.width > 1 && viewRect) {
    pageX = Math.round(box.left - viewRect.left)
    pageW = Math.round(box.width)
  }
  send({
    type: 'layout',
    pane: pane.index,
    paneRect: { x: rect.left, y: rect.top, w, h },
    viewport: { w: paperW, h: paperH },
    page: { x: pageX, y: margin, w: pageW, h: Math.max(1, paperH - 2 * margin) },
    margin,
    gap: st.gap,
    flow: st.flow,
    columns: st.columns,
    zoom: pane.zoom ?? 1,
  })
}

// 某个 CFI 区间在屏幕上占哪些矩形（笔记/手绘要贴的就是它）。§E3 的一半。
const rectsForCfi = (pane, cfi) => {
  if (!pane?.view || !cfi) return { ok: false, reason: 'no-view' }
  let resolved
  try { resolved = pane.view.resolveCFI(cfi) } catch (e) { return { ok: false, reason: 'cfi: ' + e.message } }
  if (!resolved) return { ok: false, reason: 'cfi-unresolved' }
  const hit = (pane.view.renderer?.getContents?.() ?? []).find(c => c.index === resolved.index)
  // 分页模式一次只加载一章，所以「这个 CFI 现在不在屏幕上」是常态，不是错误。
  if (!hit) return { ok: false, reason: 'not-on-screen', index: resolved.index }
  let range
  try { range = resolved.anchor(hit.doc) } catch (e) { return { ok: false, reason: 'anchor: ' + e.message } }
  if (!range?.getClientRects) return { ok: false, reason: 'no-range' }
  const hostRect = pane.el.getBoundingClientRect()
  const frameRect = hit.doc.defaultView?.frameElement?.getBoundingClientRect?.() ?? hostRect
  const ox = frameRect.left - hostRect.left
  const oy = frameRect.top - hostRect.top
  const rects = []
  for (const r of range.getClientRects()) {
    if (r.width <= 0 || r.height <= 0) continue
    rects.push({ x: r.left + ox, y: r.top + oy, w: r.width, h: r.height })
  }
  return { ok: true, index: resolved.index, rects }
}

// 反向：窗格里的一个点落在哪个 CFI 上（落笔位置 → 锚）。§E3 的另一半。
const cfiAtPoint = (pane, x, y) => {
  const contents = pane?.view?.renderer?.getContents?.() ?? []
  const hostRect = pane.el.getBoundingClientRect()
  for (const c of contents) {
    const frame = c.doc.defaultView?.frameElement
    if (!frame) continue
    const frameRect = frame.getBoundingClientRect()
    const lx = x - (frameRect.left - hostRect.left)
    const ly = y - (frameRect.top - hostRect.top)
    if (lx < 0 || ly < 0 || lx > frameRect.width || ly > frameRect.height) continue
    const range = c.doc.caretRangeFromPoint?.(lx, ly)
    if (!range) continue
    try {
      return { ok: true, cfi: pane.view.getCFI(c.index, range) }
    } catch (e) {
      return { ok: false, reason: 'cfi-from-range: ' + e.message }
    }
  }
  return { ok: false, reason: 'no-caret' }
}

const langMap = (x) => !x ? '' : (typeof x === 'string' ? x : (x[Object.keys(x)[0]] ?? ''))

// foliate 的 TOCProgress 会给每个目录项发一个全局自增 id（progress.js 的 assignIDs），
// 而 relocate 带回来的 tocItem 就是那一项。**按 id 高亮**才是准的 —— 同一章里的
// 十几个小节共用一个 href，按 href 比会把整章都点亮（这正是之前的 bug）。
const flattenToc = (items, level = 0, out = []) => {
  for (const it of items ?? []) {
    out.push({ id: it.id ?? -1, label: langMap(it.label) || '(无标题)', href: it.href ?? '', level })
    if (it.subitems) flattenToc(it.subitems, level + 1, out)
  }
  return out
}

// ── 窗格 ────────────────────────────────────────────────────────────────────

class Pane {
  constructor(index) {
    this.index = index
    this.el = document.createElement('div')
    this.el.className = 'pane'
    this.view = null
    this.location = {}
    // null = 还没被设过（'zoom' 消息或排版参数里的初值来时才落地）。
    // 写成 1 的话 applyLayout 的「只在没设过时才用排版参数」就永远不成立，
    // 于是 NC_ZOOM / 缩放面板怎么改都回到 100%。
    this.zoom = null
    this.viewport = null
    this.spacer = null
    this.zoomer = null
  }

  attach() { if (!this.el.isConnected) panesEl.append(this.el) }

  destroy() {
    resetSelection(this)
    try { this.view?.close() } catch { /* 关不掉也不影响后面 */ }
    try { this.view?.remove() } catch { /* 同上 */ }
    this.view = null
    this.el.replaceChildren()
  }

  detach() { this.destroy(); this.el.remove() }

  async load(file, startCfi) {
    this.destroy()
    this.attach()
    // 缩放三层结构，见 reader.html 的注释
    const viewport = document.createElement('div')
    viewport.className = 'viewport'
    const spacer = document.createElement('div')
    spacer.className = 'spacer'
    const zoomer = document.createElement('div')
    zoomer.className = 'zoomer'
    const v = document.createElement('foliate-view')
    zoomer.append(v)
    spacer.append(zoomer)
    viewport.append(spacer)
    this.el.append(viewport)
    this.viewport = viewport
    this.spacer = spacer
    this.zoomer = zoomer
    applyZoom(this)
    v.addEventListener('load', (e) => {
      applyStyles(this)
      // 每次 load 拿到的是新 doc，挂一次即可（bindSelection 自带幂等）
      bindSelection(e.detail?.doc)
      // 覆盖要在 foliate 自己 render 之后再补一次，否则会被它写回去
      setTimeout(() => applyColumnOverride(this), 0)
    })
    v.addEventListener('relocate', (e) => onRelocate(this, e.detail))
    this.view = v
    await v.open(file)
    patchPaginator(this)
    applyLayout(this)
    applyStyles(this)
    // 必须显式 init，否则 paginator 不会排任何一章（getContents() 恒为空）。
    await v.init({ lastLocation: startCfi || null, showTextStart: !startCfi })
  }

  get renderer() { return this.view?.renderer }

  next(distance) { return this.view?.next(distance) }
  prev(distance) { return this.view?.prev(distance) }
  goTo(target) { return this.view?.goTo(target) }
}

const panes = [new Pane(0), new Pane(1)]
let paneCount = 1
let currentFile = null
let tocSent = false

const paneOf = (m) => panes[Math.max(0, Math.min(paneCount - 1, (m?.pane ?? 0) | 0))]

// ── 选区上报（Flutter 画浮动工具条，网页只负责「把选区报上去」）──────────────
//
// 只报不拦：全程 passive 监听、没有 preventDefault / stopPropagation，原生拖选、
// 双击选词、Shift+方向键选字都照旧走浏览器自己的路径。这一段也不碰排版：
// applyLayout / applyColumnOverride / applyScrollbarHide / scrollPane 一行没动。
//
// 两条事件各管一半：
//   mouseup         松手时选区已是最终值，立刻报 —— 手感是「松手就弹」
//   selectionchange 键盘选区唯一信号，但拖选过程中会连发几十次，节流 120ms 报最后一次
// 幂等：同一份 doc 只挂一次（WeakSet）。章节切换 = 新的 doc = 自然重挂一次；
// 若拿旧 doc 反复挂，拖选一次就会报 N 次。
const selBound = new WeakSet()   // 已经挂过监听的 doc
const selTimers = new WeakMap()  // doc → 节流定时器
const selKey = ['', '']          // pane → 上一次上报的指纹（cfi + 碎片数）
let selPane = -1                 // 最近一次非空选区落在哪个窗格

const SEL_THROTTLE = 120         // selectionchange 的节流窗口（ms）
const SEL_MERGE_GAP = 16         // 同一行两段碎片水平间隙 ≤ 此值就合成一段（CSS px）

// 这个 doc 属于哪个窗格 —— 按 getContents() 认，比按鼠标坐标猜稳
const paneOfDoc = (doc) => panes.find(p =>
  (p.view?.renderer?.getContents?.() ?? []).some(c => c.doc === doc)) ?? null

const round2 = (v) => Math.round(v * 100) / 100

// 同一行的碎片合成一段：竖着重叠够多 + 水平挨得近。分页双栏视图里同一行左右两段
// 离得很远（> SEL_MERGE_GAP），不会被粘成一条横跨两栏的假矩形。
const mergeRowRects = (rects) => {
  const out = []
  for (const r of [...rects].sort((a, b) => (a.y - b.y) || (a.x - b.x))) {
    let merged = false
    for (const o of out) {
      const vOverlap = Math.min(o.y + o.h, r.y + r.h) - Math.max(o.y, r.y)
      if (vOverlap <= Math.min(o.h, r.h) * 0.5) continue
      const hGap = Math.max(o.x - (r.x + r.w), r.x - (o.x + o.w))
      if (hGap > SEL_MERGE_GAP) continue
      const left = Math.min(o.x, r.x)
      const top = Math.min(o.y, r.y)
      const right = Math.max(o.x + o.w, r.x + r.w)
      const bottom = Math.max(o.y + o.h, r.y + r.h)
      o.x = left; o.y = top; o.w = right - left; o.h = bottom - top
      merged = true
      break
    }
    if (!merged) out.push({ ...r })
  }
  return out.sort((a, b) => (a.y - b.y) || (a.x - b.x))
}

// 读一次选区 → { rects, cfi, text, quote }；空选区返回 null。
const readSelection = (pane, doc) => {
  const hit = (pane.view?.renderer?.getContents?.() ?? []).find(c => c.doc === doc)
  if (!hit) return null
  const sel = doc.getSelection?.()
  if (!sel || !sel.rangeCount) return null
  const range = sel.getRangeAt(0)
  if (!range || range.collapsed) return null
  const rawText = String(range.toString())
  // 只要有一个非空白字符就算「选中了」；纯换行/空格不算
  const flat = rawText.replace(/\s+/g, ' ').trim()
  if (!flat) return null
  // 换算口径与 rectsForCfi 完全一致：以**窗格左上角**为原点，单位 CSS px
  const hostRect = pane.el.getBoundingClientRect()
  const frameRect = doc.defaultView?.frameElement?.getBoundingClientRect?.() ?? hostRect
  const ox = frameRect.left - hostRect.left
  const oy = frameRect.top - hostRect.top
  const raw = []
  for (const r of range.getClientRects()) {
    if (r.width <= 0 || r.height <= 0) continue
    // 分页模式下整章排在一条很宽的列条里：实测 iframe 宽 12143、当前页的正文列
    // 换算到窗格坐标后 x 起点是 0，而**下一页那一列**正好从 394 开始（= 纸宽 420
    // 减去右页边距 26）—— 它会从窗格右边缘往里探 26px。选区若跨到这一段，那些
    // 碎片会把外接框撑成整整两页高，浮窗于是被夹到屏幕角落。
    // 所以裁到「这一页的正文盒」：x ∈ [margin, 纸宽 − margin]，y 只按窗格高裁。
    const boxStyle = styleFor(pane)
    const boxPaper = paperOf(boxStyle)
    const boxL = boxStyle.margin
    const boxR = boxPaper.w - boxStyle.margin
    const x0 = Math.max(boxL, r.left + ox)
    const y0 = Math.max(0, r.top + oy)
    const x1 = Math.min(boxR, r.left + ox + r.width)
    const y1 = Math.min(hostRect.height, r.top + oy + r.height)
    if (x1 - x0 <= 0.5 || y1 - y0 <= 0.5) continue
    raw.push({ x: round2(x0), y: round2(y0), w: round2(x1 - x0), h: round2(y1 - y0) })
  }
  if (!raw.length) return null
  // 选区里若含一张图，Chromium 会把那个**块级元素的整框**也报成一条 rect
  // （实测一条 356×192 的框压在正文下方，把外接框撑到两页高，浮窗被夹到
  // 屏幕角落）。文字行的高度都在同一量级，所以按中位行高过滤：明显更矮的
  // 是正常的抬升/字母 descender，明显更高的只可能是图或版面块。
  const heights = raw.map(r => r.h).sort((a, b) => a - b)
  const median = heights[heights.length >> 1]
  const rows = median > 0 ? raw.filter(r => r.h <= median * 2.5) : raw
  if (!rows.length) return null
  // CFI 走 view.getCFI(index, range)：这版 foliate 内核没有 book.cfiFromRange，
  // cfiAtPoint 用的也是这条 API。解不出来也不影响报矩形，cfi 留空。
  let cfi = ''
  try { cfi = pane.view.getCFI(hit.index, range) ?? '' } catch { cfi = '' }
  const chars = Array.from(flat)
  // quote 用**原文**（不折叠空白）：以后拿它去书里做 anchorText 自愈，得跟正文逐字对得上
  const rawChars = Array.from(rawText)
  return {
    // 合并会产生浮点尾巴（233.70000000000002），再取一次两位小数
    rects: mergeRowRects(rows).map(r => ({ x: round2(r.x), y: round2(r.y), w: round2(r.w), h: round2(r.h) })),
    cfi,
    text: chars.slice(0, 200).join(''),
    // 首尾各 32 字：以后做 anchorText 自愈要用，现在先一起发
    quote: { head: rawChars.slice(0, 32).join(''), tail: rawChars.slice(-32).join('') },
  }
}

const reportSelection = (pane, doc) => {
  const s = readSelection(pane, doc)
  if (!s) {
    // 只有「这个窗格刚才确实报过」才发清空，否则另一个窗格翻页会误关工具条
    if (selKey[pane.index]) {
      selKey[pane.index] = ''
      if (selPane === pane.index) selPane = -1
      send({ type: 'selectionClear', pane: pane.index })
    }
    return
  }
  // 指纹去重：同一个选区拖一下会触发一串 selectionchange / mouseup，别每帧都发
  const fp = s.cfi + '|' + s.rects.length
  if (fp === selKey[pane.index]) return
  selKey[pane.index] = fp
  selPane = pane.index
  send({ type: 'selection', pane: pane.index, rects: s.rects, cfi: s.cfi, text: s.text, quote: s.quote })
}

const reportDoc = (doc) => {
  const pane = paneOfDoc(doc)
  if (pane) reportSelection(pane, doc)
}

const scheduleSelection = (doc) => {
  const prev = selTimers.get(doc)
  if (prev) clearTimeout(prev)
  selTimers.set(doc, setTimeout(() => { selTimers.delete(doc); reportDoc(doc) }, SEL_THROTTLE))
}

// mouseup 路：松手就是最终选区，掐掉待发的节流报一次
const flushSelection = (doc) => {
  const prev = selTimers.get(doc)
  if (prev) { clearTimeout(prev); selTimers.delete(doc) }
  reportDoc(doc)
}

// 给一个章节文档挂监听。幂等：同一个 doc 只挂一次。
// mouseup 显式 passive —— 物理上就不可能 preventDefault。
const bindSelection = (doc) => {
  if (!doc || selBound.has(doc)) return
  selBound.add(doc)
  doc.addEventListener('selectionchange', () => scheduleSelection(doc))
  doc.addEventListener('mouseup', () => flushSelection(doc), { passive: true })
  // Esc 必须挂在**网页**这一侧：在书页里拖选完，键盘焦点在 WebView 里，
  // Flutter 那层的 _onKey 根本收不到键（实测按 Esc 什么也不发生，蓝底和浮窗一起留着）。
  // 这里清掉原生选中并报清空 —— Dart 侧收 selectionClear 就会收浮窗，不必另开协议。
  doc.addEventListener('keydown', (e) => {
    if (e.key !== 'Escape') return
    try { doc.getSelection?.()?.removeAllRanges() } catch { /* 没选区就算了 */ }
    flushSelection(doc)
  })
}

// 章节被卸载 / 窗格重排时把工具条收掉（否则选区没了还挂着一条浮窗）
const resetSelection = (pane) => {
  if (!selKey[pane.index]) return
  selKey[pane.index] = ''
  if (selPane === pane.index) selPane = -1
  send({ type: 'selectionClear', pane: pane.index })
}

// 拆分视图 = **同一本书的两个克隆**：进来时右页和左页停在同一个位置，
// 之后各自独立翻页、各自有自己的视图（单页/双页/连续）。所以这里只在
// 「刚变成两个窗格」那一下把右页对齐一次，之后**不再跟着左页走** ——
// 跟着走会变成「双页」，那就不是拆分视图了。
const placeSecondPane = async (cfi) => {
  const slave = panes[1].view
  if (paneCount < 2 || !cfi || !slave?.book) return
  try {
    await slave.goTo(cfi)
    reportLayout(panes[1])
    onRelocate(panes[1], slave.lastLocation ?? {})
  } catch (e) {
    send({ type: 'log', message: 'place pane1: ' + e.message })
  }
}

const onRelocate = (pane, detail) => {
  pane.location = detail ?? {}
  const loc = pane.location
  const r = pane.view?.renderer
  // 章内页码：paginator 只知道自己排的当前这一章（paginator.js:787-792），
  // 而且 relocate 事件根本不带这两个数（paginator.js:960-969 的 detail 只有
  // reason/range/index + fraction/size）。整本页数要等后台量完（measureBookPages）。
  let chapterPage = null
  let chapterPages = null
  if (r && r.scrolled !== true) {
    const n = Number(r.pages) || 0
    if (n > 2) {
      chapterPages = n - 2
      chapterPage = Math.max(1, Math.min(chapterPages, Number(r.page) || 1))
    }
  }
  // 章内页码 → 全书页码：加上排在它前面的所有章的页数
  const index = r?.getContents?.()[0]?.index ?? -1
  const d = pagerData && pagerData.key === pagerKeyOf(pane) ? pagerData : null
  const k = d && index >= 0 ? d.ordinal[index] : -1
  const bookPage = d && k >= 0 && chapterPage != null ? d.offsets[k] + chapterPage : null
  send({
    type: 'relocate',
    pane: pane.index,
    cfi: loc.cfi ?? '',
    fraction: typeof loc.fraction === 'number' ? loc.fraction : null,
    page: bookPage,
    pages: d ? d.total : null,
    chapterPage,
    chapterPages,
    label: langMap(loc.tocItem?.label) || '',
    tocId: loc.tocItem?.id ?? null,
    href: loc.tocItem?.href ?? '',
    atStart: loc.atStart ?? null,
    atEnd: loc.atEnd ?? null,
  })
}

// ── 全书页数（后台测量）─────────────────────────────────────────────────────
//
// foliate 的 paginator 只排得动「当前这一章」，get page()/get pages() 都是章内量
// （paginator.js:787-792）。底栏要显示「第 12 / 共 768 页」就只能自己把每一章都排一遍。
//
// 为什么量一次就够：版面被纸面常数钉死了（见 applyLayout 顶部），一章排几页只取决于
// 字号 / 行距 / 字体 / 边距 / 栏数 / 纸面尺寸 / 列区尺寸，跟窗口像素无关 —— 所以量完
// 缓存，只有版面指纹（pagerKeyOf）变了才重量。
//
// 怎么量才不打扰阅读：
//   - 另起一个**离屏** foliate-view，并且给它自己的 book：共享同一份 book 会让
//     paginator.open() 往 book.transformTarget 上再挂一个 data 监听
//     （paginator.js:649-664，CSS 被处理两遍）；两个窗格各开一份 book 本来就是
//     既有做法（setPaneCount → panes[1].load(currentFile)）。
//   - 它的 #container 用 !important 钉成可见窗格 #container 的实测矩形：paginator 的
//     页宽就是 #container 宽（paginator.js:687-688、775-777），百分比 gap 也按它换算
//     （paginator.js:714）。钉住它等于钉住了整套几何。
//   - 宿主 position:fixed 摆在 -30000px 外、pointer-events:none、z-index:-1：
//     看不见、点不到、不参与布局，也就不会让可见窗格重排或闪一下。
//   - 每 8 章让出一次主线程，阅读照常翻页。
let pagerData = null   // { key, counts, offsets, ordinal, total, ms }
let pagerJob = null
let pagerToken = 0
let pagerTimer = 0
const pagerCache = new Map()

// 量页数期间界面要知道「还在算」，所以状态单独报一条，不塞进 relocate。
const pagerState = () => ({
  type: 'pager',
  // 页数是**整本书**的，两个窗格问的是同一件事；带 pane 只是为了跟别的消息同形。
  pane: 0,
  state: pagerJob ? 'measuring' : (pagerData ? 'ready' : 'idle'),
  total: pagerData?.total ?? 0,
  sections: pagerData?.counts?.length ?? 0,
  ms: pagerData?.ms ?? 0,
})
const sendPager = () => send(pagerState())

// 版面指纹：这些值只要有一个变了，页数就得重量。
const pagerKeyOf = (pane) => {
  const st = styleFor(pane)
  const box = pane?.view?.renderer?.shadowRoot?.querySelector?.('#container')
    ?.getBoundingClientRect?.()
  const { w: paperW, h: paperH } = paperOf(st)
  const book = pane?.view?.book
  const bookId = book
    ? book.sections.length + ':' + (book.sections[0]?.id ?? '') + ':' + (book.sections.at(-1)?.id ?? '')
    : '-'
  return [
    bookId,
    Math.round(box?.width ?? 0), Math.round(box?.height ?? 0),
    paperW, paperH,
    Math.round((Number(st.margin) || 0) * 100) / 100,
    Math.round((Number(st.gap) || 0) * 100) / 100,
    Math.max(1, Math.min(2, st.columns | 0)),
    Number(st.fontSize) || 100,
    Math.round((Number(st.lineHeight) || 0) * 1000) / 1000,
    st.fontFamily || '-',
    st.justify ? 'j' : '-',
    st.hyphenate ? 'h' : '-',
  ].join('|')
}

// 顺序是 close() → 摘视图 → 摘宿主，别反过来。
// paginator 的 ResizeObserver 盯的是 #container（paginator.js:558），而 destroy() 只
// unobserve 它自己和 iframe 的 body（paginator.js:1121-1126）—— 所以 #container 离开
// DOM 时还会收到一次通知、走一遍 render()。先 close() 的话，#view 已经置空，
// render() 第一行就返回（paginator.js:755）；反过来则会让 View.columnize 拿到
// 已经换掉的 iframe 文档、documentElement 为 null，抛一个没意义的 TypeError。
// （这个 TypeError 在没装测量模块的原版里也会偶发，属 foliate 自身的老毛病，
//  这里只是不去额外触发它。）
const pagerTeardown = (job) => {
  if (!job) return
  try { job.view?.close?.() } catch { /* 关不掉不影响后面 */ }
  try { job.view?.remove?.() } catch { /* 同上 */ }
  try { job.host?.remove?.() } catch { /* 同上 */ }
}

const measureBookPages = async (pane = panes[0]) => {
  const st = styleFor(pane)
  const view = pane?.view
  if (!view?.book || !view.renderer || st.flow !== 'paginated') {
    // 连续滚动没有「页」可言：明确告诉界面「这本书没有整本页码」，别让它等
    pagerToken++
    pagerTeardown(pagerJob)
    pagerJob = null
    pagerData = null
    sendPager()
    return
  }
  const key = pagerKeyOf(pane)
  const cached = pagerCache.get(key)
  if (cached) {
    pagerToken++
    pagerTeardown(pagerJob)
    pagerJob = null
    pagerData = cached
    sendPager()
    onRelocate(pane, pane.location ?? {})
    return
  }
  if (pagerJob?.key === key) return   // 这个版面正在量，别重开
  const token = ++pagerToken
  pagerTeardown(pagerJob)

  const box = view.renderer.shadowRoot?.querySelector?.('#container')?.getBoundingClientRect?.()
  const rect = view.renderer.getBoundingClientRect?.()
  const pw = Math.max(120, Math.round(box?.width ?? 0) || Math.max(120, Math.round(paperOf(st).w)))
  const ph = Math.max(120, Math.round(box?.height ?? 0) || Math.max(120, Math.round(paperOf(st).h)))

  const host = document.createElement('div')
  host.setAttribute('data-nc-pager', '1')
  Object.assign(host.style, {
    position: 'fixed', left: '-30000px', top: '0px',
    // 与可见窗格同尺寸：@container 的横竖判定（--_max-column-count-spread）跟着一致
    width: Math.max(120, Math.round(rect?.width ?? 0)) + 'px',
    height: Math.max(120, Math.round(rect?.height ?? 0)) + 'px',
    overflow: 'hidden', pointerEvents: 'none', zIndex: '-1',
  })
  const mv = document.createElement('foliate-view')
  Object.assign(mv.style, { display: 'block', width: '100%', height: '100%' })
  host.append(mv)
  document.body.append(host)

  const job = { key, token, host, view: mv }
  pagerJob = job
  sendPager()   // state: measuring
  const alive = () => pagerJob === job && pagerToken === token
  const done = () => {
    pagerTeardown(job)
    if (pagerJob === job) pagerJob = null
  }

  const counts = []
  let ordinal = []
  let ms = 0
  try {
    await mv.open(currentFile)      // 自己的 book，见上面的注释
    if (!alive()) return done()
    applyRendererLayout(mv.renderer, st)
    // 把测量实例的列区钉成可见窗格的列区：页宽 / 页高 / 百分比 gap 全都照抄
    const sr = mv.renderer.shadowRoot
    if (sr) {
      const pin = document.createElement('style')
      pin.textContent =
        '#container { position: fixed !important; left: -30000px !important; top: 0 !important;' +
        ' display: block !important; width: ' + pw + 'px !important;' +
        ' height: ' + ph + 'px !important; max-height: none !important;' +
        ' overflow: hidden !important; }'
      sr.append(pin)
    }
    // 字号 / 字体 / 行距 / 两端对齐都在这份 CSS 里，漏了它排出来的不是同一本书
    try { mv.renderer.setStyles(cssFor(st)) } catch { /* 进不去就按书自己的排 */ }

    const secs = mv.book?.sections ?? []
    const idxs = []
    ordinal = new Array(secs.length).fill(-1)
    for (let i = 0; i < secs.length; i++) {
      if (secs[i]?.linear === 'no') continue   // 翻页不经过的章节不占页
      ordinal[i] = idxs.length
      idxs.push(i)
    }

    const t0 = performance.now()
    for (let n = 0; n < idxs.length; n++) {
      await mv.renderer.goTo({ index: idxs[n], anchor: () => 0 })
      if (!alive()) return done()
      // 字体（尤其 web font）与图片落定前后页数会差，等它们稳了再数
      const doc = mv.renderer.getContents?.()[0]?.doc
      if (doc?.fonts?.ready) { try { await doc.fonts.ready } catch { /* 没加载完就按当前排版算 */ } }
      await new Promise((ok) => requestAnimationFrame(() => ok()))
      if (!alive()) return done()
      // paginator 的 pages 里多出的两页是它自己的左右留白，正文是 pages-2
      // （foliate 自己在 #scrollToAnchor 里也是这么算的，paginator.js:939-943）
      counts.push(Math.max(1, (Number(mv.renderer.pages) || 0) - 2))
      if ((n & 7) === 7) await new Promise((ok) => setTimeout(ok, 0))
    }
    ms = Math.round(performance.now() - t0)
  } catch (e) {
    if (alive()) send({ type: 'log', message: 'pager: ' + e.message })
    return done()
  }
  if (!alive()) return done()
  done()

  const offsets = []
  let acc = 0
  for (const c of counts) { offsets.push(acc); acc += c }
  const data = { key, counts, offsets, ordinal, total: acc, ms }
  if (pagerCache.size >= 6) pagerCache.delete(pagerCache.keys().next().value)
  pagerCache.set(key, data)
  pagerData = data
  sendPager()   // state: ready
  send({
    type: 'log',
    message: 'pager: ' + data.total + ' 页 / ' + counts.length + ' 章 / ' + ms + 'ms',
  })
  onRelocate(pane, pane.location ?? {})
}

// 量页数是后台活，任何入口都不 await 它 —— 阅读不能被它卡住。
const unawaitedMeasure = (pane = panes[0]) => {
  clearTimeout(pagerTimer)
  pagerTimer = setTimeout(() => {
    measureBookPages(pane).catch((e) => send({ type: 'log', message: 'pager: ' + e.message }))
  }, 120)
}

const setPaneCount = async (n) => {
  const want = Math.max(1, Math.min(2, n | 0))
  if (want === paneCount) return
  paneCount = want
  if (want === 2) {
    panes[1].attach()
    // 右页不从头开：和左页停在同一个位置（之后各自独立，不再同步）。
    const cfi = panes[0].view?.lastLocation?.cfi
    await panes[1].load(currentFile, cfi)
    panes[1].attach()
  } else {
    panes[1].detach()
  }
  for (const p of panes.slice(0, paneCount)) { applyLayout(p); reportLayout(p) }
  // 窗格数变了 → 列区宽度变了 → 版面指纹变了，页数要重量
  unawaitedMeasure(panes[0])
  await placeSecondPane(panes[0].view?.lastLocation?.cfi)
}

async function openFile(file) {
  boot?.classList.remove('hide')
  currentFile = file
  tocSent = false
  for (const p of panes.slice(0, paneCount)) await p.load(file)
  boot?.classList.add('hide')
  applyBody(style)
  // 位置先按章内页码报（见 onRelocate），整本页数在后台量
  unawaitedMeasure(panes[0])

  const book = panes[0].view?.book
  let toc = []
  try { toc = flattenToc(book?.toc ?? []) } catch (e) {
    send({ type: 'log', message: 'getTOC: ' + e.message })
  }
  if (!tocSent) {
    tocSent = true
    send({
      type: 'opened',
      title: langMap(book?.metadata?.title),
      author: langMap(book?.metadata?.author),
      language: langMap(book?.metadata?.language),
      toc,
    })
  }
  for (const p of panes.slice(0, paneCount)) { reportLayout(p); onRelocate(p, p.view?.lastLocation ?? {}) }
  // 性能探针：从导航开始到「第一章排完并报出位置」的毫秒数
  window.__tOpen = Math.round(performance.now())
}

const bytesToFile = (bytes, name) => {
  const u8 = bytes instanceof Uint8Array ? bytes : new Uint8Array(bytes)
  return new File([u8], name || 'book.epub', { type: 'application/epub+zip' })
}

// 连续滚动时「真正能滚的那一个」随流式而变化：
//   分页（scrolled = false）时 #container 自己 overflow:auto；
//   连续滚动时 foliate 把 #container 铺满、内容全在 iframe 里，
//   滚的是宿主给的 .viewport（light DOM），而 #container 没有可滚空间。
// 早先只滚 #container，于是连续滚动下滚轮完全静默（实测 scrollWidth == clientWidth）。
const scrollPane = (pane, dy, dx) => {
  const sr = pane?.view?.renderer?.shadowRoot
  const cands = [
    pane?.el?.querySelector?.('.viewport'),
    sr?.querySelector?.('#container'),
    sr?.querySelector?.('iframe')?.contentDocument?.scrollingElement,
  ].filter(Boolean)
  let moved = false
  for (const el of cands) {
    if (dy && el.scrollHeight > el.clientHeight + 1) { el.scrollTop += dy; moved = true }
    if (dx && el.scrollWidth > el.clientWidth + 1) { el.scrollLeft += dx; moved = true }
  }
  if (!moved && cands.length) cands[0].scrollTop += dy || 0
  return { moved, tops: cands.map((el) => Math.round(el.scrollTop ?? 0)) }
}

// ── 消息分发 ────────────────────────────────────────────────────────────────

const dispatch = async (m) => {
  switch (m.type) {
    case 'panes':
      await setPaneCount(m.n ?? 1)
      break

    case 'open': {
      let file
      if (m.src) {
        const blob = await (await fetch(m.src)).blob()
        file = new File([blob], m.name || m.src.split('/').pop() || 'book.epub')
      } else {
        file = bytesToFile(m.bytes, m.name)
      }
      await openFile(file)
      break
    }

    case 'mode': {
      // 带 pane 就是「只改这一个窗格」（拆分视图里两个窗格各有各的视图）
      const targets = (m.pane === undefined || m.pane === null)
        ? panes.slice(0, paneCount)
        : [paneOf(m)]
      if (m.pane === undefined || m.pane === null) {
        style = { ...style, ...(m.style ?? {}) }
      } else {
        for (const p of targets) p.style = { ...(p.style ?? {}), ...(m.style ?? {}) }
      }
      for (const p of targets) {
        const st = styleFor(p)
        const prevFlow = p.appliedFlow
        const prevCols = p.appliedColumns
        p.appliedFlow = st.flow
        p.appliedColumns = st.columns
        applyLayout(p)
        if ((prevFlow !== undefined && prevFlow !== st.flow) ||
            (prevCols !== undefined && prevCols !== st.columns)) {
          // 换流/换栏要重排：foliate 靠重新 goTo 当前 CFI 触发
          const cfi = p.location?.cfi
          if (cfi) { try { await p.goTo(cfi) } catch { /* 重排失败就停在原地 */ } }
        }
        applyStyles(p)
        reportLayout(p)
      }
      // 版面参数变了（字号 / 边距 / 栏数 …）→ 指纹跟着变，页数要重量
      unawaitedMeasure(targets[0])
      break
    }

    // 缩放已交给宿主（WebView2 / iframe）去做，这条消息只留下记录：
    // reportLayout 会把它报回去，方便调试时确认两边一致。
    case 'zoom': {
      const targets = (m.pane === undefined || m.pane === null)
        ? panes.slice(0, paneCount)
        : [paneOf(m)]
      for (const p of targets) {
        p.zoom = Math.max(0.25, Math.min(6, Number(m.value) || 1))
      }
      break
    }

    case 'goto':
      await paneOf(m).goTo(m.cfi)
      break

    case 'href':
      await paneOf(m).goTo(m.href)
      break

    case 'next':
      await paneOf(m).next(1)
      break

    // 翻一整跨页。双页不是「两个 view 各翻一次」—— 那是把两个独立的书页
    // 拼在一起，两边会各走各的（早先的 bug）。真正的双页是 foliate 自己排的
    // 两栏：flow=paginated + max-column-count=2，一次 next 就是一整跨页。
    case 'spread':
      await paneOf(m).next((m.d ?? 1) > 0 ? 1 : -1)
      break

    case 'prev':
      await paneOf(m).prev(1)
      break

    case 'fraction':
      await paneOf(m).goTo({ fraction: m.value })
      break

    case 'scroll':
      scrollPane(paneOf(m), m.dy ?? 0, m.dx ?? 0)
      break

    case 'toc': {
      const book = panes[0].view?.book
      send({ type: 'opened', title: langMap(book?.metadata?.title), author: langMap(book?.metadata?.author), language: langMap(book?.metadata?.language), toc: flattenToc(book?.toc ?? []) })
      break
    }

    case 'location':
      send({ type: 'location', pane: paneOf(m).index, ...paneOf(m).location })
      sendPager()
      break

    // 界面想主动要一次整本页数（比如刚打开面板）。已经量过就直接复用缓存。
    case 'pager':
      if (pagerData) sendPager()
      else unawaitedMeasure(paneOf(m))
      break

    case 'rects': {
      const p = paneOf(m)
      send({ type: 'rects', id: m.id, pane: p.index, ...rectsForCfi(p, m.cfi) })
      break
    }

    case 'cfiAt': {
      const p = paneOf(m)
      send({ type: 'cfiAt', id: m.id, pane: p.index, ...cfiAtPoint(p, m.x, m.y) })
      break
    }

    // 宿主点了浮窗的空白 / 按了 Esc：把网页里那层原生选中也撤掉。
    // 只清 Dart 侧的 _sel 是不够的 —— doc.getSelection() 还挂在那儿，
    // 蓝底会一直铺在纸上，看起来像「选中了但工具条没了」。
    case 'clearSelection': {
      const p = paneOf(m)
      for (const { doc } of p.view?.renderer?.getContents?.() ?? []) {
        try { doc.getSelection?.()?.removeAllRanges() } catch { /* 没选区就算了 */ }
      }
      if (selKey[p.index]) {
        selKey[p.index] = ''
        if (selPane === p.index) selPane = -1
      }
      break
    }
    case 'ping':
      send({ type: 'pong' })
      break

    default:
      send({ type: 'log', message: 'unknown message: ' + m.type })
  }
}

const handle = async (raw) => {
  let m = raw
  if (typeof m === 'string') { try { m = JSON.parse(m) } catch { return } }
  if (!m || typeof m.type !== 'string') return
  try { await dispatch(m) } catch (err) {
    send({ type: 'error', message: String(err?.message ?? err) })
  }
}

window.addEventListener('message', (e) => {
  // iframe 路：只认自己父窗口发来的
  if (e.source && e.source !== parent) return
  handle(e.data)
})

// WebView2 宿主桥：载荷是同一个 JSON 字符串
if (host) host.addEventListener('message', (e) => handle(e.data))

window.addEventListener('resize', () => {
  for (const p of panes.slice(0, paneCount)) { applyLayout(p); applyStyles(p); reportLayout(p) }
  // 列区尺寸进指纹：窗口一改，页数可能就不同（指纹没变时它自己会命中缓存）
  unawaitedMeasure(panes[0])
})

// ── 独立打开时的便利入口（Flutter 侧不依赖）────────────────────────────────
// ?src=书的 URL &mode=single|singleScroll|spread|spreadScroll|split &frac=0..1
const STANDALONE_MODES = {
  single: [1, false],
  singleScroll: [1, true],
  spread: [2, false],
  spreadScroll: [2, true],
  split: [1, false],
}

const standalone = async () => {
  const q = new URLSearchParams(location.search)
  const src = q.get('src')
  if (!src) return
  const mode = q.get('mode')
  const spec = STANDALONE_MODES[mode]
  if (spec) style = { ...style, columns: spec[0], flow: spec[1] ? 'scrolled' : 'paginated' }
  const blob = await (await fetch(src)).blob()
  await openFile(new File([blob], src.split('/').pop() || 'book.epub'))
  const frac = parseFloat(q.get('frac') ?? '')
  if (Number.isFinite(frac)) await panes[0].goTo({ fraction: frac })
  if (mode === 'split') await setPaneCount(2)
  for (const p of panes.slice(0, paneCount)) { applyLayout(p); applyStyles(p); reportLayout(p) }
}

window.__reader = {
  open: (u, n) => (async () => {
    const blob = await (await fetch(u)).blob()
    await openFile(new File([blob], n || u.split('/').pop()))
  })(),
  view: (i = 0) => panes[i]?.view,
  mode: (s) => dispatch({ type: 'mode', style: s }),
  rects: (cfi, i = 0) => rectsForCfi(panes[i], cfi),
  cfiAt: (x, y, i = 0) => cfiAtPoint(panes[i], x, y),
  toc: () => flattenToc(panes[0]?.view?.book?.toc ?? []),
  selection: (i = 0) => {
    const doc = panes[i]?.view?.renderer?.getContents?.()?.[0]?.doc
    return doc ? readSelection(panes[i], doc) : null
  },
  panes: () => paneCount,
  setPanes: (n) => setPaneCount(n),
  pager: () => ({
    state: pagerJob ? 'measuring' : (pagerData ? 'ready' : 'idle'),
    total: pagerData?.total ?? 0,
    sections: pagerData?.counts?.length ?? 0,
    first: pagerData?.counts?.slice(0, 5) ?? [],
    ms: pagerData?.ms ?? 0,
  }),
  dump: () => ({
    title: langMap(panes[0]?.view?.book?.metadata?.title),
    sections: panes[0]?.view?.book?.sections?.length ?? 0,
    panes: paneCount,
    location: panes[0]?.location ?? null,
    contents: (panes[0]?.view?.renderer?.getContents?.() ?? []).length,
  }),
}

panes[0].attach()
applyBody(style)
send({ type: 'ready' })
standalone()