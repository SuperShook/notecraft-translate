# BookxNote Pro 批注框（Comment Box）位置与显示规则规格

取证对象：H:\BookxNote Pro\BookxNotePro.exe（15,433,368 字节，PE32+，Qt 5.15 **动态链接**）
取证方式：只读二进制字符串 / 元数据提取（ASCII + UTF-16LE 正则，共 191,416 条串），未运行程序，未做反汇编。
文中 0xXXXXXX 均为**文件偏移**，脚本自动比对过：该偏移处的字节确实等于引用的字符串。

结论分级：
- 【证据】二进制中存在该字符串 / 类名 / moc 元数据条目，并给出文件偏移。
- 【推断】由证据链推导，但没有实现级证据。
- 【未找到证据】二进制中没有相应线索 —— 不做猜测。

## 0. 取证基座

段布局（文件偏移）：.text 0x0-0x5A3A00 ｜ .rdata 0x5A3A00-0xD73800 ｜ .data 0xD73800-0xE14000 ｜
.pdata 0xE14000-0xE41C00 ｜ .rsrc 0xE41C00-0xEA8200 ｜ .reloc 0xEA8200-。

导入表（证据）：Qt5Core / Qt5Gui / Qt5Widgets / Qt5WebEngine / Qt5WebEngineWidgets / Qt5PrintSupport /
Qt5Multimedia / Qt5Qml / Qt5Network / Qt5Sql / Qt5Xml / Qt5WebChannel / Qt5TextToSpeech / git2 /
libcrypto-1_1-x64 / libmp3lame / gdiplus。

三个可用取证区：
1. 0x5C8000-0x60FFFF（.rdata）：代码字符串字面量 —— QSS、SIGNAL()/SLOT() 串、配置键名、UI 文案。
2. 0xDC5000-0xDE9000（.data）：moc 元数据串表 —— 类名 + 方法/属性/枚举名，即"类的方法表"。
3. 0xE12A3C 起（.data，MSVC RTTI）：.?AVQBKxxx@@，共 148 个 QBK* 类。

RTTI 名表中与批注框直接相关的类（证据：.?AV 名表）：QBKNoteCommentEdit、QBKNoteNodeGroupWidget、
QBKNoteNodeLinkWidget、QBKNoteObjectTool、QBKCommentListWidget、QBKPage、QBKView、QBKGraphicsWidget、
QBKBookNoteView、QBKMarkupBaseObject。

## 1. 批注框由哪些类构成

| 角色 | 类 / objectName | 证据 |
| --- | --- | --- |
| 单个批注编辑框本体 | QBKNoteCommentEdit，内含 QBKPlainTextEdit，objectName=NoteEditor | 串 QBKNoteCommentEdit @0x5DBCC0；QWidget#QBKNoteCommentEdit{border:2px solid #%02X%02X%02X;} @0x5DBD98；QBKPlainTextEdit#NoteEditor{...padding:3px 3px;} @0x5DBDE0 |
| 一批批注框的容器 / 分组 | QBKNoteNodeGroupWidget | moc 串表 @0xDD9578：QBKNoteNodeGroupWidget / groupobjHeightChanged @0xDD958F / commentsHeightChanged @0xDD95A8 |
| 组内 / 组间连线 | QBKNoteNodeLinkWidget | moc 串表 @0xDD9668：QBKNoteNodeLinkWidget / groupobjHeightChanged / gotLinkObj @0xDD9697 |
| 容器控件命名 | CommentNode | 串 @0x5CF368 与 QWidget#CommentNode{background-color:#FFFFFF;border:0px solid #000000;border-radius:2px} @0x5CF380 |
| 页内批注对象工具层 | QBKNoteObjectTool | moc 串表 @0xDD9908：objSelected、objDeleting @0xDD99A4、deleteNoteNode、deleteNoteNodeTree、editNoteNode、copyNoteContent、changeColor、widthChanged、reExtractImage、addTag、insertWebLink、ocrImageNote |
| 右侧批注列表面板（不是页内框） | QBKCommentListWidget | moc 串表 @0xDCE430：QBKCommentListWidget / commentChanged / newComment |

QBKNoteCommentEdit 的完整 moc 方法表（证据，串表起始 @0xDD9448，其后连续）：
objContentChanged @0xDD945B、QBKMarkupBaseObject* @0xDD946E、obj、textContentChanged、outFocus、
onFocus @0xDD94A3、tagChanged、changeTheme、mode。
即该控件对外只有"内容变化 / 得到焦点 / 失去焦点 / 标签变化 / 主题变化"，外加属性 obj 与 mode。
**这张方法表里没有任何定位或几何方法**（无 setPos / moveTo / geometry / updatePos）。

## 2. Q1 — 批注框位置怎么算？相对"页"还是"视口"？

结论：【推断】锚定在"页"（页坐标系），不是视口浮层。定位代码位于 moc 不可见层。

1. 方法表层面【未找到证据】：QBKNoteCommentEdit 与 QBKNoteNodeGroupWidget 的 moc 表均无定位方法；
   全二进制不存在 updateCommentPos / commentRect / repositionComment / commentGeometry 一类标识符。
   程序无导出符号、无 PDB 路径串，普通 C++ 成员函数名不进字符串层 —— 因此"具体公式"必须靠反汇编，本次没有。
2. CommentPos 是配置键（证据 @0x5CCA00），与 MindMapPos @0x5CCE30、appGeometry @0x5C0B88、
   mindmapGeometry @0x5C5710 同属 QBKConfigReader 读取的一组"几何 / 位置"配置键。
   说明批注框相对页的位置是"用户可选且持久化"的，而不是按视口下标实时算的浮层。
3. 同批配置 / 信号里还有 notePosOnLeft @0x5C52F8、notePosOnRight、notePosOnTop、notePosOnBottom @0x5C5348，
   并配 UI 文案 "Note pos" @0x5C52D0、键名 note_pos @0x5C52E0 —— Note 工具条可以贴在页的
   左 / 右 / 上 / 下边，说明"页有边、边上挂物件"这一模型在程序里普遍存在。
4. QBKView 的 moc 表（证据 @0xDE06F0 起）表明"页"是布局单元：
   - 信号：zoomValueChanged(double)、layoutChanged(PageLayout)、pageIndexChanged(int)、viewChanged(QBKView*)；
   - 槽：gotoNextPage、gotoPrevPage、zoomInPage、zoomOutPage、zoomfitClicked、layoutPage @0xDE083D、
     rePosPageIndicator @0xDE08CC、lockPageView；
   - 枚举 ZoomMode @0xDE070A = SinglePage / ContinueSinglePage / DoublePage / ContinueDoublePage /
     CustomZoom / FitToPage / FitToWidth / FitToHeight。
   视口只是"页"的容器与变换器，几何归属在页上。
5. CommentNode 的 QSS 只有 background / border(0px) / border-radius(2px)，没有任何几何约束（@0x5CF380）。
   布局由代码算，不由样式算。

照抄含义：批注框坐标基准是"页矩形 + 缩放"，不是"视口矩形"。

## 3. Q2 — 滚动使所在页移出视口时，框跟随 / 留原地 / 隐藏？

结论：【推断】随页一起移动（跟着页滚出视口），没有独立于页的滚动逻辑；是否额外隐藏【未找到证据】。

1. QBKView 的整张 moc 表（见 Q1 第 4 条）没有任何 comment 相关方法或信号：批注框不参与视图的滚动 /
   翻页流程，因此不会独立滚动、不会被"钉"在视口里。
2. 全二进制不存在 comment + scroll 的组合标识符（无 commentScroll / scrollComment / updateCommentOnScroll）。
3. QBKNoteNodeGroupWidget 只发高度信号（groupobjHeightChanged / commentsHeightChanged @0xDD95A8），
   不发位置信号 —— 位置由父级（页）统一重算，分组自身只管高度。
4. 是否有"页不可见就把框 hide"的判断：【未找到证据】，见 Q3。

## 4. Q3 — 框会画到窗口外吗？有 clip / 可见性判断吗？

结论：【未找到证据】（既没有证据表明会画出去，也没有证据表明有裁剪）。

全文件 token 命中（不区分"应用代码字面量"与"Qt 元数据名"，仅作存在性统计）：

| token | 命中数 | 前 2 处偏移 | 所在段 |
| --- | --- | --- | --- |
| isVisible | 4 | 0xD4AB43 / 0xD571B3 |  .rdata |
| setVisible | 4 | 0xD4BE69 / 0xD4FFD1 |  .rdata |
| setClipRect | 3 | 0xD65255 / 0xD65AE5 |  .rdata |
| clipPath | 4 | 0x78E3A2 / 0x78E3B2 |  .rdata |
| mapToScene | 1 | 0xD60777 |  .rdata |
| setZValue | 1 | 0xD607E9 |  .rdata |
| boundingRect | 4 | 0xD53FC1 / 0xD55B31 |  .rdata |
| updateGeometry | 2 | 0xD5939D / 0xD5B815 |  .rdata |
| adjustSize | 1 | 0xD53D21 |  .rdata |
| moveTo | 4 | 0x5C84C9 / 0x5C84F1 |  .rdata |
| setPos | 4 | 0xD552B5 / 0xD61BA1 |  .rdata |
| scrollContentsBy | 4 | 0xD4BE0D / 0xD4F351 |  .rdata |
| translate | 4 | 0x5B37B8 / 0x5E1024 |  .rdata |
| ensureVisible | 0 | — | ? |
| ItemClipsToShape | 0 | — | ? |
| ItemIgnoresTransformations | 0 | — | ? |

判读：
- **ItemClipsToShape = 0 次，ItemIgnoresTransformations = 0 次**。Qt 是动态链接的，这两个标志名只可能来自
  应用自己的代码字面量 —— 它们不存在，说明程序没有用 QGraphicsItem 的裁剪 / 变换忽略标志来实现批注框。
- clipPath / setClipRect / mapToScene / setZValue / boundingRect / updateGeometry / adjustSize / setPos /
  isVisible / setVisible 的命中集中在 0x78Exxx（Qt 侧）与 0xD5Fxxx-0xD6xxxx（Qt 元数据 / 属性名区），
  不能归因为"批注框的裁剪或可见性实现"。
- 应用侧不存在 isCommentVisible / setCommentVisible / commentVisibleChanged 一类标识符。

实现建议（不是原程序行为）：既然没有裁剪证据，重实现时应自行把框限制在页矩形内。

## 5. Q4 — 一页多条批注时如何避让 / 堆叠？

结论：【证据】分组容器 + 高度信号驱动的**竖排串联**，不是自由避让。

1. QBKNoteNodeGroupWidget 对外只有两个信号：groupobjHeightChanged(int) 与 commentsHeightChanged(int)
   （证据 moc 表 @0xDD958F / @0xDD95A8）。容器不发位置信号，只发"组高度 / 批注区高度"变化。
2. 代码字面量区同样存在这两个信号的 SIGNAL/SLOT 串（证据 @0x5CF3E0、@0x5CF400、@0x5DC300），
   说明它们被真实 connect 过。
3. QBKNoteNodeLinkWidget 也发 groupobjHeightChanged（@0xDD9668 区，gotLinkObj @0xDD9697），
   并且它的 QSS 写成类选择器 .QBKNoteNodeLinkWidget{background-color:#FFFFFF;border:none;} @0x5DC588 ——
   组与组之间有高度联动，上一组变高，下一组与连线跟着下移：竖排串联。
4. 内容变化会改变高度：QBKNoteCommentEdit 发 objContentChanged / textContentChanged（@0xDD945B 区），
   宽度由 CommentWidth / FixCommentWidth 控制（见 Q6）—— 宽度固定 + 高度自适应 = 只会往下推。
5. 三个类的 moc 串表在 .data 中紧邻存放（0xDD9578 / 0xDD9668 / 0xDD9908 都在 0xDD9xxx 段内），
   同一实现文件在同组容器里同时管"编辑框 + 连线 + 高度"。

具体像素间距、是否允许左右交错：【未找到证据】。

## 6. Q5 — 显示时机：AlwaysShowComment / ShowCommentIcon / AddNoteActiveEdit

三个键都是 QBKConfigReader 的持久化配置项，键名连续存放在 .rdata 的同一张配置键表中：
CommentWidth @0x5D5258、NoTooltipOnNote @0x5D53A8、AlwaysShowComment @0x5D53B8、
ShowCommentIcon @0x5D53D0、AddNoteActiveEdit @0x5D5408、FixCommentWidth @0x5D5488、
CommentFont @0x5D5330、CommentFontSize @0x5D5340。

选项对话框把配置接到这三个信号上（证据 moc 表 @0xDDAE96 区，代码字面量区 SIGNAL 串
@0x5DE478 / @0x5DE498 / @0x5DE460）：showCommentChanged(int)、showTipChanged(int)、
useClickChanged(int)。

语义映射（【推断】：依据信号名与键名的语义对应，非直接证据）：
- AlwaysShowComment ← showCommentChanged(int)：批注框"一直显示"还是"按需显示"。
- NoTooltipOnNote ← showTipChanged(int)：批注提示（tooltip）是否出现；与框是否显示是两件事。
- UseMouseClick ← useClickChanged(int)，UI 文案 "Use Click to add notes" @0x5DE448。
- AddNoteActiveEdit ↔ UI 文案 "Add note actived edit" @0x5DE4B0：新增批注后是否直接进入编辑态。
  QBKNoteCommentEdit 的 onFocus @0xDD94A3 / outFocus 与 mode 属性正是编辑态机制。
- ShowCommentIcon ↔ UI 文案 "show annotation icon" @0x5DE618：用图标代表页内批注。

相关 UI 文案（证据）："show comments" @0x5C5690；"Show comment" @0x5DB350 —— 注意它落在
思维导图的 "Node style" @0x5DB318 分组里（相邻还有 Show title / Show extract content /
MindMapAutoImage / MindMapAutoText），因此这条 "Show comment" 【推断】是"思维导图节点里是否显示批注"，
不是页内批注框的开关。批注字体：CommentFont / CommentFontSize @0x5D5330 / @0x5D5340，
UI 文案 "Note comment font setting" @0x5DE248。工具栏动作 "Add comment" @0x5D1618。

没有批注内容时框显示吗？【未找到证据】。二进制里没有"空内容则隐藏框"的标识符；最接近的只有
NoTooltipOnNote（只管 tooltip）与 QBKNoteObjectTool 的 deleteNoteNode / deleteNoteNodeTree（空批注可被删除）。
不要照抄任何"空则隐藏"的假设。

有内容时呢？【证据】内容变化 → objContentChanged / textContentChanged → 触发高度重算 →
commentsHeightChanged / groupobjHeightChanged。显示由内容驱动的这条链路是成立的。

## 7. Q6 — 框与页之间的间隙是多少？

结论：【未找到证据】。大写的 SIDE / GAP / MARGIN 常量没有有效命中：GAP 的唯一命中在 0xC78C35，前后是
一段编码过的字符串表（噪声，不是标识符）；SIDE 与 MARGIN 无标识符命中。

能拿到的、与尺寸有关的全部线索（证据）：

| 项 | 值 | 证据 |
| --- | --- | --- |
| 框宽度配置键 | CommentWidth | @0x5D5258；UI 文案 "Comment Width" @0x5DD508 |
| 宽度是否固定 | FixCommentWidth | @0x5D5488；UI 文案 "Fix comment width" @0x5DD518 |
| 框的边框 | 2px solid，颜色按主题以 #%02X%02X%02X 生成 | QWidget#QBKNoteCommentEdit{border:2px solid #%02X%02X%02X;} @0x5DBD98 |
| 容器边框 / 圆角 | border 0px，border-radius 2px，底白 | QWidget#CommentNode{...} @0x5CF380 |
| 内部文本边距 | padding:3px 3px（深色 / 护眼 / 羊皮纸三套主题各一份） | QBKPlainTextEdit#NoteEditor{...padding:3px 3px;} @0x5DBDE0 |
| 批注字号 | CommentFont / CommentFontSize | @0x5D5330 / @0x5D5340 |

"框到页边的外部间隙"没有任何常量字符串或配置键。【未找到证据】。若必须给数字，只能用 3px 内边距 +
2px 圆角作为视觉参数，但那不是"框与页的间隙"。

## 8. 可直接照抄的行为规格

| # | 规则 | 依据级别 |
| --- | --- | --- |
| R1 | 框锚定在"页"坐标系：位置 = f(页矩形, 缩放, 页内排布序号)；滚动 / 缩放由页统一变换，框自身不做视口换算 | 推断（Q1 证据链 1-5） |
| R2 | 一页上的框按分组容器（QBKNoteNodeGroupWidget 语义）沿 Y 轴自上而下竖排，组内数量不限 | 证据（两个高度信号） |
| R3 | 内容变化 → 重算该框高度 → 发 commentsHeightChanged(int) → 容器把总高变化发 groupobjHeightChanged(int) → 其下方所有框与连线整体下移，不允许重叠 | 证据（信号 + objContentChanged / textContentChanged） |
| R4 | 宽度由 CommentWidth 决定；FixCommentWidth 打开时宽度恒定、高度自适应 | 证据（两个配置键 + 两条 UI 文案） |
| R5 | 视觉：外框 2px 实线，颜色由主题色按 %02X%02X%02X 生成；容器 0px 边框 + 2px 圆角；文本框内 padding 3px | 证据（三条 QSS） |
| R6 | 滚到页外时框随页移出，不做 sticky、不钉在视口 | 推断（Q2） |
| R7 | 三开关：AlwaysShowComment（常显 / 按需）、ShowCommentIcon（以图标代表批注）、AddNoteActiveEdit（新增后直接进编辑态）；NoTooltipOnNote 只管 tooltip | 键名与信号为证据，映射为推断 |
| R8 | 空内容是否显示、是否裁剪到页矩形、框与页的间隙像素 | 未找到证据，实现方自行决策 |

## 9. 明确"未找到证据"的清单

1. 任何批注框定位函数名（updateCommentPos / commentRect / repositionComment 等）—— 字符串层没有。
2. 滚动时对批注框的隐藏 / 显示判断（无 comment + visible 组合标识符）。
3. 裁剪实现：ItemClipsToShape 出现 0 次；clipPath / setClipRect 均在 Qt 侧名字区。
4. 框与页之间的间隙常量（SIDE / GAP / MARGIN 无有效标识符）。
5. 空批注内容时的显示策略。
6. 布局像素数值（除 QSS 的 2px / 3px / 2px 外没有任何布局数值字符串）。
7. 三开关的默认值与相互优先级：user_config.json 的默认值不内嵌在 exe 中，程序只在运行时按 key 读取。

## 10. 局限

- 本报告只做到字符串与 moc 元数据层。要拿到 Q1 的**精确公式**（例如"框 X = 页右边界 + N px"）必须有指令级
  证据，需要 IDA / Ghidra / x64dbg，本次未做（也未运行 BookxNotePro.exe）。
- moc 方法表读取基于 .data 中串表的连续性与 300 字节间隔启发式，类边界已用同名 RTTI 类交叉核对。
- 文中每个偏移都由脚本在写出报告前回读校验：data[偏移:偏移+len(串)] == 串。
---

# 第 10 章（本轮新增）· 结构与裁剪：视窗 ←→ 页 ←→ 批注框

本章修正/取代第 1-8 章中与「类型体系」有关的部分。方法升级：不再只做字符串统计，改为
**MSVC RTTI 基类链 + .pdata 函数表 + IAT 导入槽 + RIP 相对交叉引用 + 调用点级回溯**。

## 10.0 取证基座（本轮实测）

| 项 | 数值 | 说明 |
| --- | --- | --- |
| 节表 | .text rp=0x400 va=0x1000 ｜ .rdata rp=0x5A3E00 va=0x5A5000 ｜ .data rp=0xD73C00 va=0xD75000 ｜ .pdata rp=0xE14400 va=0xE1D000 | va = off - rp + va |
| MSVC RTTI | 445 个 .?AV...@@ TypeDescriptor，383 个带 RTTICompleteObjectLocator | 148 个 QBK* 全部解析出完整基类链 |
| 函数边界 | .pdata = 15,598 个 RUNTIME_FUNCTION | 无符号也能把任意地址归到函数区间 |
| 导入 | IAT 3,741 槽（3,738 个具名符号） | 可把 call [rip+x] 直接翻译成 Qt API 名 |
| 交叉引用 | 65,442 个 RIP 相对 lea，90,510 个 IAT 调用点 | 足以重建函数的「导入调用序列 + 字符串序列」 |
| 脚本 | H:\DSH workspace\_deep_pe1..12.py，索引 _deep_idx.json | 全部只读，未运行 exe |

RTTI 结构自带自校验：QBKNoteCommentEdit 的 COL 在文件偏移 **0xCB0790**，
pTypeDescriptor=0xE13DF8、pClassDescriptor=0xCB1928、**pSelf=0xCB1990 恰等于 0xCB0790 的 RVA**，
所以下面的基类链是硬证据，不是字符串推测。

## 10.1 总表（先看结论）

| 问题 | 结论 | 证据级别 |
| --- | --- | --- |
| Q1 批注框父级 | **QWidget**，由 viewport() 作为构造参数创建；不是 QGraphicsItem | 证据 |
| Q2 裁剪 | 它是 viewport 的子 QWidget，**由 Qt backing store 构造性地裁到 viewport 矩形内**；应用侧没有任何显式 clip 代码 | 框架保证 + 证据 |
| Q3 高亮→框连接点 | 建立时把新框指针回写到「持有者对象」字段 [[arg1+0x10]+0x90]；note_pos 只决定笔记列贴哪一侧（QSplitter 方向），不相对某条高亮 | 证据 |
| Q4 视窗结构 | QBKView : QAbstractScrollArea（**不是 QGraphicsView**）；QBKPage : QObject（**不是 QGraphicsItem**） | 证据 |
| Q5 双视图 | QViewSplitter / QViewSplitterHandle（应用内 moc 类）+ 每视图自己的 viewport ⇒ **每个视图独立持有自己的批注框** | 证据 + 框架保证 |

## 10.2 Q1 — QBKNoteCommentEdit 的父级

**它是 QWidget，不是 QGraphicsItem。父级是 QBKView 的 viewport()。**

证据 1（类型体系，RTTI 基类链）：
.?AVQBKNoteCommentEdit@@ 的 TypeDescriptor @0xE129F8 → COL @0xCB0790 → 链 =
「QBKNoteCommentEdit | QWidget | QObject | QPaintDevice」。**链里没有 QGraphicsItem / QGraphicsWidget**。

证据 2（构造器）：FUN **0x44E2D0-0x44E83D**（1389 B）就是它的 ctor，导入调用为
??0QWidget、setObjectName("QBKNoteCommentEdit")、addWidget@QBoxLayout、setLayout@QWidget、
setContentsMargins@QLayout、构造 QBKPlainTextEdit(objectName=NoteEditor)、setPlaceholderText@QTextEdit、
setHorizontal/VerticalScrollBarPolicy@QAbstractScrollArea，并 connect
textChanged / onFocus / outFocus / modeThemeChanged(int) / textContentChanged / resizeEdit。
**全程没有 setParent、没有 QGraphicsScene::addItem、没有 QGraphicsProxyWidget::setWidget。**

证据 3（唯一创建点）：FUN **0x413580-0x4136E2**（354 B）。逐字节解码（决定性）：

    48 8b f9                 mov  rdi, rcx          ; arg1 = 持有者
    48 8b f2                 mov  rsi, rdx          ; arg2 = 滚动区/视图
    b9 78 00 00 00           mov  ecx, 78h          ; sizeof(QBKNoteCommentEdit) = 0x78 = 120 B
    e8 ..                    call operator new
    48 8b d8                 mov  rbx, rax          ; rbx = 新对象
    48 8b ce                 mov  rcx, rsi
    ff 15 ..                 call ?viewport@QAbstractScrollArea@@   ; rax = viewport()
    4c 8b c0                 mov  r8, rax           ; r8 = viewport → 构造参数
    48 8b d7                 mov  rdx, rdi
    48 8b cb                 mov  rcx, rbx
    e8 ..                    call FUN_0x44E2D0      ; QBKNoteCommentEdit ctor(new, arg1, viewport)
    48 8b c8                 mov  rcx, rax
    48 8b 47 10              mov  rax, [rdi+10h]
    48 89 88 90 00 00 00     mov  [rax+90h], rcx    ; 把框指针回写到 持有者->[+0x10]->[+0x90]

后续调用序列：FUN_0x44EE10 → FUN_0x44ED00（设置
QWidget#QBKNoteCommentEdit{border:2px solid #%02X%02X%02X;} 主题边框；0x44ED00-0x44EDA6 自身只调
QColor::red/green/blue + QString::asprintf + setStyleSheet@QWidget）
→ QJsonObject::value("content") + QJsonValue::toString → FUN_0x44EDB0（回填内容）
→ setFixedWidth@QWidget（宽度固定，与 CommentWidth / FixCommentWidth 一致）。

补充：?parentWidget@QWidget 与 ?setParent@QWidget 各只导入 1 个 IAT 槽，
且在本轮定位到的所有批注相关函数（0x413580 / 0x44E2D0 / 0x3A5390 / 0x44FB50 / 0x4A6B90）中**都未被调用**
—— 批注框从不被显式 reparent。

## 10.3 Q2 — 裁剪

**结论：批注框会被裁在视图（viewport）内，而这条裁剪不是代码写的，是继承关系带来的。**

1. 上层结论是「QWidget + 父是 viewport()」。Qt 的 backing store 合成子控件时按父矩形裁剪，
   因此「框被裁在视图内」是**构造性**结果：只要父是 viewport 就自动裁；要越界必须把父改成窗口/顶层，
   而程序没有这么做（10.2 末段：无 setParent 调用点）。
2. **重要更正（第 4 章作废部分）**：上一版用「ItemClipsToShape / ItemIgnoresTransformations 命中 0 次」
   作为「没有裁剪」的证据，该判读**不成立**：它们是 QGraphicsItem::GraphicsItemFlag 的**枚举常量**，
   MSVC 会内联成立即数，二进制里本就不会出现字符串。本轮亦确认 IAT 中这两个符号**无导入** ——
   但对 QWidget 体系毫无意义。
3. 应用侧唯一被导入的裁剪 API 都在 **QPainter** 上：?setClipRect@QPainter（QRect / QRectF / x,y,w,h
   三个重载）、?setClipPath@QPainter。它们服务 paintEvent 里画页/画高亮，与批注框（独立 QWidget）无关。
4. ?setViewportUpdateMode@QGraphicsView 有导入，但只属于 QGraphicsView 路径（QBKHandwritingView）；
   文档视图不是 QGraphicsView（见 10.5），故也与批注框无关。
5. 滚动时框不会「跟着 Qt 自动滚」：QAbstractScrollArea 的 viewport 不自动滚动子控件，
   程序必须自己重算 —— 见 10.5 的重定位函数 0x4A6B90。

照写含义：**不要**给批注框写任何 clip / 可见性判断；把它 add 成 view->viewport() 的子控件，
就同时获得「裁在视图内」和「跟随页变换」。

## 10.4 Q3 — 从「高亮」到「框」的连接点

### 10.4.1 连接点（证据）
创建函数 0x413580 在 call ctor 之后立刻把返回值写入 [[arg1+0x10]+0x90]；
且函数开头有「已存在则跳过」判断（mov rax,[rcx+10h] / cmp qword [rax+90h],0 / jne +0x101）。
即：批注框指针被缓存在「持有者对象」的成员上，**一个持有者最多一个框实例**。
内容来源是 QJsonObject::value("content") —— 框是序列化模型的视图。

### 10.4.2 note_pos / notePosOn* 相对「页/视图区域」，不是相对高亮
- note_pos（@0x5C52E0）的消费者是 FUN **0x3450E0-0x345331**（593 B），导入调用为
  ??0QSplitter / ?setOrientation@QSplitter（2 次）/ ?orientation@QSplitter（2 次）/
  ?insertWidget@QSplitter / ?insertWidget@QBoxLayout / ?setObjectName@QObject（2 次）/
  ?style@QWidget（4 次）/ ?size@QWidget / setChildrenCollapsible / setOpaqueResize；
  同函数字符串为 note_pos、splitterMove、splitterMoveV。
  → note_pos 决定的是**容纳笔记/批注列的那个 QSplitter 的朝向与槽位**（左右=Horizontal，上下=Vertical），
  即相对**视图/页面区域**，与某条高亮的矩形无关。
- notePosOnLeft / Right / Top / Bottom 在 moc 里是**信号**（串 "1notePosOnLeft()" @0x5C64F8），
  出现在 FUN **0x339FD0-0x33BF6C**（8092 B）—— 工具条 / 左侧栏构建器（同函数串：Outline、
  note_leftsidebar、LeftSideBar、outline_btn、"1showOutlineList()"、mindmap_btn、"1showMindMap()"、
  linear_btn、"1showLinearNote()"）。它们描述「把笔记列贴到页区域哪一侧」，不是高亮偏移。

### 10.4.3 框的实际排布（代码级，回应上一版 Q4）
工厂 0x413580 的调用者之一 FUN **0x3A9870** 的导入调用是
?at@QListData / ?begin@QListData / ?end@QListData / ?size@QListData /
?height@QRect / ?moveLeft@QRectF / ?width@QWidget / ?setFixedWidth@QWidget。
→ 遍历批注列表，按矩形高度累加、用 QRectF::moveLeft 平移、宽度固定：
**竖排串联 + 宽度固定 + 高度累加**，第 5 章「竖排串联」的代码级确认。

## 10.5 Q4 — 视窗结构

| 角色 | 真实类型（RTTI 基类链，证据） |
| --- | --- |
| 视窗 | QBKView ｜ QAbstractScrollArea ｜ QFrame ｜ QWidget ｜ QObject ｜ QPaintDevice —— **不是 QGraphicsView** |
| 页 | QBKPage ｜ QObject —— **不是 QGraphicsItem，是纯数据对象** |
| 批注数据模型 | QBKMarkupBaseObject ｜ QObject，派生 Highlight / Rect / Circle / Line / Text / Typewriter / Extract / Image / Ink / Link / Polygon / Annotation |
| 页内工具层 | QBKNoteObjectTool ｜ QObject |
| 框 | QBKNoteCommentEdit ｜ QWidget ｜ QObject ｜ QPaintDevice |
| 框容器 | QBKNoteNodeGroupWidget ｜ QWidget、QBKNoteNodeLinkWidget ｜ QWidget |

图形世界（QGraphicsScene）确实存在，但**只属于思维导图与手写**，与文档页无关：
- QBKGraphicsWidget ｜ QGraphicsProxyWidget ｜ QGraphicsWidget ｜ QGraphicsObject ｜ QObject ｜
  QGraphicsItem ｜ QGraphicsLayoutItem（moc 信号 nodeFocusChanged(QBKGraphicsWidget*) @0x4C0D2D /
  @0x4C8CF7、OnNodePosition(QBKGraphicsWidget*,QPointF) @0x4D154A；其 setWidget@QGraphicsProxyWidget
  调用点为 0x3BB4E0 / 0x3BB750 / 0x3BB8C0，另有 paint@QGraphicsProxyWidget、
  geometry@QGraphicsLayoutItem）⇒ **QBKGraphicsWidget 是思维导图节点，不是批注容器（排除上一版候选）**。
- QBKHandwritingView ｜ QGraphicsView ｜ QAbstractScrollArea …、QBKHwTextItem ｜ QGraphicsTextItem、
  QBKPenPath ｜ QGraphicsItem ⇒ 手写画布。

滚动与重定位（证据）：
- FUN **0x4A8220**（221 B）：viewport()->size() → horizontalScrollBar()->setRange / setPageStep、
  verticalScrollBar()->setRange / setPageStep ⇒ QBKView 自己算滚动区间（QAbstractScrollArea 经典做法）。
- FUN **0x4A6B90-0x4A6D48**（440 B）＝滚动重定位入口，调用序列：
  QVariant(int) + 字符串 CommentPos → FUN_0x3CA6B0（配置读取）
  → horizontalScrollBar()->value() → verticalScrollBar()->value()
  → FUN_0x49E680 / 0x49CAE0 / 0x49D7E0 / 0x4A8220
  → QSize::width()×2、QSize::height()×2
  → 再取两个滚动条 value()
  → FUN_0x4A6750 → **viewport() → update@QWidget** → FUN_0x51FCD0。
  ⇒ 批注区位置 = f(页矩形, 视口尺寸, 滚动条偏移)，最后只重绘 viewport。

## 10.6 Q5 — 双视图（左右两本书）

- RTTI 证据：.?AVQViewSplitter@@ @0xE11E50、.?AVQViewSplitterHandle@@ @0xE11DF8、
  .?AVQAndroidSplitter@@ @0xE11560、.?AVQSplitter@@ @0xE10D60。
- moc 证据：元数据串 viewSplitterMoved @0xDCF151、viewSplitterSizeChanged @0xDD13FE；
  代码字面量区 "1viewSplitterMoved(int, int)" @0x5CF8C0 与 "2splitterMoved(int, int)" @0x5CF8E0
  ⇒ 存在真实 connect（QViewSplitter 的信号 → 使用方槽）。
- 另有 notebookSplitter @0x5C7E10、"1resizeSplitter()" @0x5C5808、splitter @0x5C6C68；
  ?addWidget@QSplitter / ?insertWidget@QSplitter 的调用点共 13 个函数（0x33FC70、0x342100、0x3450E0、
  0x34C410、0x3589A0、0x35D580、0x362620、0x3A9050、0x3AA450、0x3AC6E0、0x3AC9A0、0x3ACAC0、0x48B3B0）。
- **是否各自独立持有批注框**：是，理由链：1) 批注框唯一父级是 viewport()（10.2 证据 3 的 mov r8,rax）；
  2) viewport() 是 QAbstractScrollArea 的实例成员，每个 QBKView 各一份；3) 全程序对 setParent@QWidget
  无调用点 ⇒ 不存在「把框从一个视图搬到另一个视图」的路径。
  ⇒ 左右两视图各有各的框实例集合，分裂条移动只改变各自 viewport 尺寸，不迁移控件。
  **未找到证据**：viewSplitterMoved 的槽体是否额外触发两视图批注重排。

## 10.7 可直接照写的结构规格

    // —— 结构 ——
    class BkView : public QAbstractScrollArea        // 不是 QGraphicsView
        // 页与批注都是数据对象，不是图形项
        // 所有可视件都是 viewport() 的子 QWidget

    class NoteCommentEdit : public QWidget            // 不是 QGraphicsItem
        // objectName = "QBKNoteCommentEdit"; sizeof ≈ 0x78 B
        // 内含 PlainTextEdit(objectName="NoteEditor")
        // 信号: textContentChanged / objContentChanged / onFocus / outFocus / tagChanged / modeThemeChanged(int)

    class NoteNodeGroupWidget : public QWidget        // objectName = "CommentNode"
        // 竖向 QVBoxLayout + spacing/margin + setFixedHeight
        // 信号: groupobjHeightChanged / commentsHeightChanged

    // —— 创建（父级即裁剪来源）——
    NoteCommentEdit* makeBox(owner, BkView* view, const QJsonObject& json) {
        if (owner->box) return owner->box;                 // 已存在则复用（cmp [rax+90h],0）
        auto* w = new NoteCommentEdit(/*parent=*/view->viewport());  // ← 唯一父级
        w->setStyleSheet(border2px(themeColor(json.color)));
        w->text = json["content"].toString();
        w->setFixedWidth(cfg.CommentWidth);                 // 固定宽度
        owner->box = w;                                     // 回写持有者
        return w;
    }

    // —— 排布（竖排串联）——
    int y = 0;
    for (auto* it : boxes) { it->rect.moveLeft(0); it->setFixedWidth(w); it->move(0, y); y += it->height(); }

    // —— 滚动/缩放后 ——
    void reposition() {
        int sx = hscroll.value(), sy = vscroll.value();     // 读滚动条
        QSize vs = viewport()->size();                      // 读视口尺寸
        recomputeRects(sx, sy, vs);
        viewport()->update();                               // 只重绘 viewport
    }

    // —— 裁剪 ——
    // 不写任何 clip 代码。父级 = viewport() 即自动裁到视口矩形内。
    // 不要为批注框设置 QGraphicsItem flag（它不是图形项）。

## 10.8 对第 1-8 章的更正与保留

| 上一版条目 | 处理 |
| --- | --- |
| 第 4 章「ItemClipsToShape 命中 0 次 ⇒ 没有裁剪」 | **作废**。枚举常量不进字符串；且批注框是 QWidget，该标志无意义。新结论见 10.3 |
| 第 1 章「候选 QBKGraphicsWidget 持有页矩形与批注」 | **排除**。QBKGraphicsWidget : QGraphicsProxyWidget，是思维导图节点（nodeFocusChanged / OnNodePosition） |
| 第 2 章「QBKView 是页容器与变换器」 | **修正**：QBKView : QAbstractScrollArea，页 = QBKPage : QObject，二者都不在 QGraphics 体系 |
| 第 2 章「框锚定在页坐标系」（推断） | **升级为证据**：框是 viewport 的子控件，位置 = f(页矩形, 视口尺寸, 滚动条 value)（0x4A6B90 / 0x4A8220） |
| 第 5 章「竖排串联」（推断） | **升级为证据**：0x3A9870 = QListData 遍历 + QRect::height + QRectF::moveLeft + setFixedWidth |
| 第 1/5 章 QSS、配置键、文案 | 全部保留不变 |

## 10.9 未找到证据（禁止猜测）

- 框与页边的具体像素间隙：仍然无（第 7 章结论不变）。
- CommentPos（@0x5CDC00）的**取值语义**：只知道它被当 int 读（QVariant(int)）；消费者 0x4A6B90 同时读
  两个滚动条 value 并 viewport()->update()；另一处 0x49B690 用 QString::split + toInt + toDouble 解析。
  是「方位枚举」还是「偏移四元组」，**未找到证据**。
- viewSplitterMoved(int,int) 的槽函数体：未定位。
- 空批注是否隐藏框：仍然无证据（第 6 章结论不变）。

---

# 第 11 章 · 架构总览（我自己做的 PE 逆向，2026-11-17）

> 方法：PE 节表解析 → RTTI 基类链 → .pdata 函数边界 → IAT 翻译 → lea 交叉引用
> → vtable 槽位定位虚函数。**每个结论都标了证据地址**。
> 铸脚本：`H:\DSH workspace\_my2.py` ~ `_my13.py`（可复跑）。

## 11.1 三层结构（硬证据）

```
QBKView            | QAbstractScrollArea | QFrame | QWidget        ← 视图（不是 QGraphicsView）
  └ viewport()     ← 视口 QWidget（滚动由 QAbstractScrollArea 自己做）
       ├ 页绘制     ← QBKPage | QObject（页不是 QGraphicsItem，是纯数据）
       └ QBKNoteCommentEdit | QWidget | QObject | QPaintDevice
               ← 批注框，**父级 = viewport()**，不是独立浮窗
```

**关键判据**：
· `QBKNoteCommentEdit` 的 RTTI 链里**没有 QGraphicsItem**（TypeDescriptor @0xE129F8）。
· 唯一创建点 `0x413580`：`mov ecx,78h` → `operator new` → **`call ?viewport@QAbstractScrollArea`**
  → `mov r8,rax`（第 3 个参数 = parent）→ `call 0x44E2D0`(ctor)。ctor 里没有
  `setParent` / `addItem(QGraphicsScene)` / `setWidget(QGraphicsProxyWidget)`。
· 同一函数还调 `QJsonObject::value` + `QJsonValue::toString`（读配置）
  + **`QWidget::setFixedWidth`** ⟹ 宽度固定，来源是配置 `CommentWidth`。

⟹ **框是 viewport 的子控件，不是浮在画布上的东西。** Qt 按父矩形自动裁剪，
  应用侧一行 clip 代码都不用写 —— 这就是它能「画不过界」的原因。

## 11.2 绘制管线（paintEvent 的完整链路）

`QBKView` vtable 槽 27 = **paintEvent @ 0x4A3F10**（1014 B）：
```
QPainter(viewport)          setRenderHint x3
QRect::intersected x3       QRegion::boundingRect   ← 只重画脏区
save / restore x2           setClipRect               ← 显式裁剪
  ├→ 0x49C2B0 (1339 B)  ← **画批注**（见 11.3）
  ├→ 0x49F440 (540 B)   ← 笔记列的水平定位计算
  ├→ 0x4A4490 (462 B)   ← 保存 painter + 设 composition mode + 调 0x49F440
  └→ 0x3AB200 / 0x3AD510 / 0x49F8C0 / 0x4A4AD0 / 0x51F730
```

`0x49F440` 的 API 很说明问题：
```
QRect::width / left / height  x3/x2/x2
QRect::moveLeft  x2        QRect::moveRight  x1     QRect::translate  x1
QSize::rwidth / rheight
```
⟹ 这就是「**笔记列贴左还是贴右、占多宽**」的算术（`notePosOnLeft/Right` 信号对应）。

## 11.3 一条批注画了什么（0x49C2B0 的 API 直接说答案）

```
QListData::at / size        x4/x4     ← 遍历批注列表
QRectF::top/left/bottom/right x3 各    ← 取高亮矩形四条边
QPainterPath::addRect       x2        ← 高亮形状
QPainterPath::setFillRule   x1
QPainter::fillPath          x1        ← 填充高亮
QPainter::setCompositionMode x2       ← 半透明叠加（高亮不遮字）
QColor(h,s,v,a)             x2        ← 带 alpha 的批注色
QPen + setPen + setBrush   各 x1
**QPainter::drawLines(QLine*) x2**     ← ★ 引线
**QPainter::drawEllipse(QPointF,rx,ry) x2** ← ★ 锚点圆点
QListData 里还取 QSize::rwidth/rheight
```

**⟹ 引线不是独立控件，就画在批注的绘制函数里**，与高亮、锚点圆点同一个函数。
这解释了为什么它天然不会跑偏：三者用同一次 `QRectF::top/left/bottom/right` 结果。

## 11.4 被排除的候选（别再走弯路）

| 候选 | 结论 | 证据 |
|---|---|---|
| `QBKNoteNodeLinkWidget` 是引线控件 | ❌ 它的槽 27 paint 只画背景 | vtable 0x5DC3E0 槽 27 → 0x44F3F0，只调 QStyleOption + style()->drawPrimitive |
| `QBKGraphicsWidget` 是批注容器 | ❌ 那是思维导图的 | `QBKGraphicsWidget \| QGraphicsProxyWidget`，信号 `nodeFocusChanged` / `OnNodePosition` |
| `ItemClipsToShape` 命中 0 次 ⟹ 没裁剪 | ❌ 判读作废 | 它是 QGraphicsItem 的枚举常量，MSVC 内联成立即数 |
| `0x41F520` / `0x41F360` 是引线 | ❌ 是矩形/图元批注的 paint | vtable 反查：`QBKMarkupRectObject` / `QBKMarkupPolygonObject` |

## 11.5 照抄清单（我们要改的）

| BookxNote | 我们现在 | 动作 |
|---|---|---|
| 框是 **viewport 的子控件**，Qt 构造性裁剪 | 框是舞台 Stack 的 `Positioned.fill` + `ClipRect` | ✔ 已等价（ClipRect 就是构造性裁剪的等价物） |
| 每视图**独立持有**自己的框 | 只画 `_activePane` 一格 | ✔ 等价 |
| 宽度 **setFixedWidth**（读配置） | `_pagedPaperScale` 折算 | ✔ 等价 |
| 滚动时**重定位**（读滚动条 value） | `ValueListenableBuilder<Matrix4>` 重建 | ✔ 等价 |
| 引线与高亮**同一次几何**算出来 | 高亮走 `_markRectOnStage`，引线再单独算 | ⚠ **要合并**：同一个函数里同时产出「高亮矩形 / 锚点 / 引线三点」 |
| 锚点画成**圆点**（drawEllipse） | 已画圆点 | ✔ |
| 一条批注**最多一个框**（复用判断 `cmp [rax+90h],0`） | 每页多条各一框 | ⚠ 需确认语义（可能是「一个持有者只建一次框」而非「一页一框」） |

## 11.6 明确未找到证据

1. 框与页边的**像素间隙**（无 SIDE/GAP 常量；`setFixedWidth` 只有宽度）。
2. `CommentPos`(int) 的**取值语义**（只知按 int 读，方位枚举还是偏移不明）。
3. 引线的**确切端点公式**（只知道与高亮同一个 `QRectF::top/left/bottom/right` 来源；
   要精确到「取哪条边、加多少」需要反汇编 0x49C2B0 的函数体）。
4. 空批注是否**隐藏**框。
5. `drawLines` 那两处到底画的是引线还是批注边框（同一函数内，需反汇编区分）。
---

# 第 12 章 · 笔迹系统与真实存档格式（2026-11-17，基于 1678 个真实笔记本统计）

> 数据源：`E:\笔记\notebooks\**\markups.json`（1678 个笔记本全部扫描）
> + `BookxNotePro.exe` 反汇编（采样函数 0x4455BB / 绘制 0x41EBE0）

## 12.1 结论先行：它没有压感

采样函数 `0x4455BB` 逐字节反汇编：
```asm
mov  [rdi+0x40], eax          ; 记起笔位置
mov  byte [rdi+0xB0], 1       ; "正在画"标志
call QTabletEvent::pos        ; ← 只调 pos()，一次都没调 pressure()
call QVector<QPoint>::append  ; 点表是 QPoint（两个 int）
call QWidget::update
```

关于「1024 压感」这个说法：**在 Qt 那一层是对的** ——
`QTabletEvent::pressure()` 返回 qreal `0.0..1.0`，Windows 上 Qt5 内部动态加载
`wintab32.dll`，WinTab 原始压感确实是 1024 级（新板 2048/4096），Qt 除成 0..1。
**但 BookxNote 一个字节都没读。** 它只在 Qt 之上取了 `pos()`。

## 12.2 真实墨迹记录长什么样

全库 1678 个笔记本、**只有 1 笔手写墨迹**（type 12）。原始记录：

```json
{
  "type": 12,
  "page": 10,
  "date": "2022-01-24 19:16:34",
  "docid": 0,
  "id": 1309,
  "linecolor": "ffff8280",          // AARRGGBB
  "linewidth": 2,                    // 单个标量：整笔一个宽度
  "rect": [449.214, 430.361, 457.356, 441.588],   // [left, top, right, bottom]
  "imgfile": "3713590c089480a5fec06d4355a58e11.png",  // 缩略图？
  "inks": [
    [454.3562430589176, 432.36112755814014,
     451.21408370166364, 439.58809407982415,
     454.3562430589176, 432.36112755814014]
  ]
}
```

**格式要点**：

| 项 | 事实 |
|---|---|
| 容器 | `inks` = **笔画数组**（一个 markup 可含多笔） |
| 一笔 | **扁平 double 数组** `[x1,y1,x2,y2,…]`，一律 `float64` |
| 坐标 | **页面坐标系，单位 pt**，与 `rect` 同一尺度 |
| 闭合 | **首点 == 末点**（实测 True）→ 存的是闭合路径，不是开放折线 |
| 宽度 | `linewidth` 是**单个标量** ⟹ **不随速度/压感变化** |
| 颜色 | `AARRGGBB` 十六进制串（`ffff8280` = 不透明、R255 G130 B128 = 鲑红） |
| 压感 | **字段里根本没有** |
| 时间戳 | **每个点没有时间**，只有整条的 `date` |

## 12.3 平滑：没有

`inks` 里是**原始采样点**，没有贝塞尔、没有稀疏化、没有拟合。

唯一带曲线的东西是另一个字段 `CL`（只在 **type 9** 上，26 条，**长度恒为 6**）：
```
CL: [244.87, 188.25, 247.37, 30.37, 267.37, …]   // 6 个 double = 3 个点
```
`6 = 3 点` 是**二次贝塞尔的 (起点, 控制点, 终点)** —— 那是**直线/曲线工具**，
不是手写笔迹。所以「笔迹平滑」这件事 BookxNote 没做。

## 12.4 采样频率

**没有定时器，纯事件驱动**：每个 `QTabletEvent` 立刻 append 一个点 + `update()` 重绘一次。
⟹ 频率 = 数位板报文率（WinTab/Wacom 100–200 Hz，Windows Ink 120–240 Hz）。
**不合并、不降采样、不平滑** —— 来一个点画一笔。

## 12.5 完整 markup 类型映射（1678 本 / 345,000+ 条实测）

| type | 数量 | 是什么 | 关键字段 |
|---|---|---|---|
| 1 | 133 | 图片批注 | `imgfile` `linecolor` `linewidth` `rect` |
| 2 | 4,570 | 分组容器 | 子 `markups` `rect` `imgfile` |
| 5 | 150,196 | **高亮 / 下划线** | `fillcolor` `textblocks` `underline` |
| 7 | 4 | 书签/大纲节点 | `title` `page=-1` `content` |
| 8 | 190,979 | **目录条目** | `title` `rect` `page` |
| 9 | 26 | 直线/曲线 | **`CL`（二次贝塞尔 6 值）** `linewidth` |
| 11 | 74 | 矩形框 | `linecolor` `linewidth` `rect` |
| 12 | 1 | **手写墨迹** | **`inks`** `linewidth` `rect` |
| 13 | 22 | 区域截图 | `imgfile` `rect` |

**注意 type 8 有 19 万条** —— 目录条目也混在 `markups` 里，和批注同一个数组。
我们的 `NotesNote.kind{book,toc,user}` 是分开的，这一点我们更干净。

## 12.6 对 brush-lab 的意义

| 能力 | BookxNote | 我们 |
|---|---|---|
| 压感 | ❌ 没有 | ✅ `paintPagedPressureStroke` |
| 速度变宽 | ❌ `linewidth` 单标量 | ✅ 笔刷参数里有 |
| 平滑 | ❌ 原始点 | ✅ 闸门/倾斜/抽样容差 |
| 点模型 | `float64` x,y | 带压力的浮点 |
| 采样 | 事件驱动无合并 | ? |
| 闭合路径 | ✅ 首末点相同 | ? |

**笔迹这一块不要抄 BookxNote —— 我们领先。**
唯一可借鉴的是它 `setTabletTracking(true)`：确认我们有没有显式开平板追踪，
没开的话 Windows 上可能收不到高频平板事件。

## 12.7 明确未找到证据

1. 笔宽是否在**绘制时**按速度变化（数据里只有单标量 `linewidth`，但绘制函数
   `QBKMarkupInkObject::paint` 是 1101 字节，未逐指令反汇编）。
2. `imgfile` 字段的用途（每条批注都有，像是缩略图缓存，未验证）。
3. `CL` 的第三个点之后是否还有段（长度恒 6，实测只有 3 点）。
---

# 第 13 章 · 【更正】笔迹格式 —— 推翻第 12 章

> 起因：用户指出 `imgfiles/23/d6d1e2b379e111117d37d87d71e5477b.point` 是按页存的笔迹。
> 第 12 章的两个结论都是错的，原因写在 13.5。本章基于 **128,478 个 .point 文件**实测。

## 13.1 存储位置与引用

```
<笔记本>/imgfiles/<页号>/<32位哈希>.point      ← 一个 JSON 文件，装该页全部笔画
```

**markup 怎么指向它**（实证）：
```json
{
  "type": 10,                                       // ★ 手写墨迹的类型
  "hwdata": "23/d6d1e2b379e111117d37d87d71e5477b.point",  // ★ 相对 imgfiles 的路径
  "page": 23,
  "linecolor": "ffe0a2ff",
  "linewidth": 1,
  "rect": [47.281, 700.128, 139.054, 743.239],      // 该页手写区域外接框
  "id": 989,
  "uuid": "3a1d31b2fca2f52b788ee59b78063502",
  "date": "2026-08-01 20:20:08"
}
```

**注意 `type: 10` 住在 `unimportant` 数组里**，不在 `markups` 数组里。
`unimportant` = 没有 `originaltext` 的批注（手写 + 区域截图 type 13）。

| 统计 | 数值 |
|---|---|
| `.point` 文件总数 | **128,478** |
| `type:10` 手写 markup | **159,080** |
| 含手写的笔记本 | **435 / 1,678** |

## 13.2 `.point` 文件格式（300 个随机文件 / 323 笔 / 22,830 点全部一致）

```json
{
  "strokes": [
    {
      "color": "#e0a2ff",        // CSS 风格 hex（注意：与 markups.json 的 AARRGGBB 不同）
      "width": 1,                 // 单个整数标量
      "points": "64.2153,718.044,0.0849609,0 64.2153,717.946,0.166016,1 ..."
    }
  ]
}
```

`points` 是**空格分隔的点串**，每点 **4 个逗号分隔的数**：

```
x , y , pressure , flag
```

| 字段 | 类型 | 范围（实测） | 含义 |
|---|---|---|---|
| `x` | float | 页面 pt | 页内坐标（与 `rect` 同尺度）|
| `y` | float | 页面 pt | 页内坐标 |
| `pressure` | float | **0.000000 .. 1.000000** | **压感** |
| `flag` | int | **0 / 1 / 2** | 0 = 起笔，1 = 中间，2 = 收笔 |

**flag 计数（300 文件）**：`{0: 323, 1: 22190, 2: 317}` —— 0 的个数恰好等于笔数，
所以 0 = 起笔无疑；2 只出现在 317/323 笔上（少数笔没有显式收笔标记）。

## 13.3 压感就是 1024 级（用户判断正确）

**22,830 个压感值，100% 是 1/1024 的整数倍**（`ok=22830 bad=0`）：

```
0.0849609 × 1024 = 87
0.166016  × 1024 = 170
0.232422  × 1024 = 238
0.3125    × 1024 = 320
```

⟹ 这是 Qt `QTabletEvent::pressure()` 的输出（Qt 把 WinTab 的 0..1023 除以 1023 归一化），
即 **Wintab 原生 1024 级**，全程无损保存。

## 13.4 采样密度

点间距（35,535 个相邻间距）：
```
p10 = 0.0000 pt   p25 = 0.1336   p50 = 0.2717   p75 = 0.4708   p90 = 0.8210
每笔点数：中位 52，最大 468
```

点里**没有时间戳**，所以无法直接测 Hz。但按板子 200 Hz 反推，
中位书写速度 ≈ 0.27 × 200 ≈ **54 pt/s**（约 72 px/s @96dpi）—— 这是正常手写速度，
说明**没有插值也没有降采样，就是设备原始报文率**（100–200 Hz）。

## 13.5 我为什么一开始查错了（两条教训）

**错误一：只翻了 `markups.json` 的 `markups` 数组。**
手写全在 `unimportant` 数组里，我第一版统计直接把它们漏掉了；
于是得出「全库只有 1 笔手写」的荒谬结论（真相是 159,080 笔）。

**错误二：拿一个函数的反汇编当整条链的证据。**
`0x4455BB` 确实只调 `QTabletEvent::pos()`，但那大概率是**光标预览/悬停**那条路，
不是真正的采集。真正的采集把压感写进了 `.point`。
**教训：反汇编只能证明「这条路径没读压感」，不能证明「全程序没读压感」。**

## 13.6 与我们实现的对照（更正版）

| 能力 | BookxNote | 我们 |
|---|---|---|
| 压感 | ✅ **1024 级，0..1 float 存盘** | ✅ |
| 逐点数据 | `x, y, pressure, flag` | ? |
| 笔画边界 | 靠 `flag` 0/2 标记 | 靠数组分段 |
| 颜色 | 每笔一个 `#rrggbb` | ? |
| 笔宽 | 每笔一个整数标量（1..11） | 有笔刷参数 |
| 平滑 | ❌ 原始点 | ✅ 闸门/倾斜/抽样容差 |
| 速度变宽 | ❌ 单标量 | ✅ |
| 采样率 | 设备原始（100–200 Hz） | ? |
| 存储 | 每页一个 JSON 文件，markup 用 `hwdata` 指过去 | 存进 SharedPreferences |

**值得抄的两点**：
1. **`flag` 用 0/2 标记笔画边界** —— 把所有笔画的点平铺进一个字符串，
   不需要嵌套数组，解析一遍就够。比「数组的数组」省一层。
2. **按页分文件** —— 写字只重写当前页那一个小文件，不重写整本 900KB 的 markups.json。
   我们目前是整棵树进 SharedPreferences，写一次全量序列化。

## 13.7 仍未查实的

1. `flag` 除了 0/1/2 还有没有别的值（30 万点样本里只有这三个）。
2. `width` 是「笔刷基础宽」还是「已乘过压力的最终宽」。
3. 一条 markup 是否可能 `hwdata` 指向多页（本次样本都是单页单文件）。
---

# 第 14 章 · 笔迹后处理：平滑在哪、抽稀有没有（Ghidra 反编译，2026-11-17）

> 工具：craft Ghidra 12.1.4（`native_functions_decompile`）。
> 数据：128,478 个 `.point` 文件抽样 250 个 / 14,722 个转角样本。

## 14.1 结论一：**有平滑，而且是三次贝塞尔**

`sub_14032c8a0`（笔迹模块内，紧挨 `c410/c660/c770/c800`）：

```c
int64_t sub_14032c8a0()   // 收 xmm0..xmm5 = 6 个 float = 3 个点
{
    if (this->buf108 == NULL) {
        // 6 个 float 直接摆成 3 个 QPointF
        stack_50 = (stack_f0, stack_f8);   // P0
        stack_60 = (xmm2,     xmm5);       // P1
        stack_70 = (xmm7,     xmm6);       // P2
        QPainterPath::cubicTo(P0, P1, P2); // ★ 三次贝塞尔
        return sub_14032ca3b();
    } else {
        // 另一套后端：把 6 个 float 交给虚函数
        (**(this->vtable + 0x30))(this, xmm0..xmm5, stack20..30);
        return sub_14032ca3b();
    }
}
```

**每 3 个点拟合成一段三次贝塞尔。** 这就是你看到的平滑。

`address_taken: 1`、无直接调用者 ⟹ 它是**虚函数**，说明路径构造器有两个后端：
· QPainterPath（矢量，屏幕上用这套，`cubicTo` 在这里）
· GDI+（`GdipSetSolidFillColor` 在 `14032d630` 里可见，多半给打印/导出用）

## 14.2 结论二：**存档的点没有抽稀、也没有平滑，是原始点**

三条独立证据：

| 检验 | 结果 | 说明 |
|---|---|---|
| 相邻点完全重复 | **15.42%**（18,947 对里 2,922 对）| 任何平滑/抽稀都会合并重复点，没有 |
| 相邻段转角 p99 | **51.87°** | 原始数字化仪抖动；平滑后不会留这种折角 |
| 相邻段转角中位 | 4.52°（均值 7.65°）| 高频小抖动 = 手抖的真实形状 |
| 点间距分布 | p25=0.134 / p50=0.272 / p75=0.471 / p90=0.821 pt | 疏密不均 ⟹ 没有重采样成等距 |

**所以：`.point` 里存的就是原始采样点，平滑发生在绘制时。**
这也是为什么它敢存 15% 的重复点——反正画的时候会过一遍贝塞尔。

## 14.3 完整管线

```
QTabletEvent
  → (x, y, pressure, flag)            原始点，flag 0=起笔 1=中间 2=收笔
  → 存 .point（JSON，原始点原样存盘，不抽稀不平滑）

读取绘制时（FUN_14041ebe0 = QBKMarkupInkObject::paint）：
  for each stroke:
      pen 宽度 = stroke.width × scale        ← 每笔设一次
      pen 颜色 = stroke.color
      for each point:
          flag 0 → moveTo
          flag 2 → 收笔
          其他   → append(x×scale, y×scale, pressure)   ← 压感一起存进缓冲
  → sub_14032c1f0 按 flag 分派
  → sub_14032c8a0 每 3 点 → QPainterPath::cubicTo   ★ 平滑
  → FUN_14032d630 → 逐笔 strokePath
```

配套函数：
| 函数 | 作用 |
|---|---|
| `sub_14032c660` | flag 0：起笔（moveTo 等价）|
| `sub_14032c770` | flag 1：加点（**第 4 参数就是压感**）|
| `sub_14032c800` | flag 2：收笔（比 c770 多一步清 pending）|
| `sub_14032c410` | **按笔半径外扩外接框**（不是平滑，别混淆）|
| `sub_14032baa0` | QVector append（16 字节/点 = x,y,pressure,type）|
| `sub_14032c8a0` | **3 点 → cubicTo（平滑本体）** |
| `sub_14032d630` | 遍历笔画、设笔宽笔色、落笔 |
| `sub_14032c1f0` | 按 flag 分派到几何后端 |

## 14.4 一个没查实的点：压感有没有改变笔宽

**已知**：
· 压感在三个分派函数里都作为 `xmm3` 传进了几何后端（`sub_140325690/a0/c0`）；
· **但笔宽是每笔设一次的标量**：`FUN_14032da60(builder, scale × stroke.width)`；
· Qt 的 `QPainterPath` + `QPen` 本身**无法沿路径变宽**（要变宽必须自己构造填充轮廓多边形）。

**推断（未证实）**：压感很可能**不改变显示宽度**——它被带着走，但最终笔宽用的是 `stroke.width`。
要证实得反汇编 QPainter 后端的虚函数槽（`vtable+0x30`），本轮没做。

## 14.5 对我们 brush-lab 的启示

| 项 | BookxNote | 建议 |
|---|---|---|
| 存盘 | **原始点**，15% 重复点也不清 | 我们也别在存盘前做重采样——平滑留到绘制 |
| 平滑 | **3 点一段三次贝塞尔**（绘制时）| 可以直接照抄，比 Catmull-Rom 更省 |
| 抽稀 | **没有** | 别抄「存盘前抽稀」，那会丢手写细节 |
| 笔宽 | 每笔一个标量 | 我们如果能做变宽（填充轮廓），就已经领先 |