# T07 整体代码质量审查 · 2026-11-14

本报告为 macOS 静态审查。源码基线 main @ d43a842；已同步最新远端、读取 ai/DECISIONS.md D01–D04，以下行号以该基线为准。
未修改任何应用或测试代码。Flutter SDK 安装下载失败（No route to host）。未运行任何检查：Flutter pub get / analyze / test 均未执行，也未构建或运行应用。
下述“现象”描述源码中的分支、调用或状态关系；用户界面表现均待 Windows 验证。
本报告依据用户已裁定的“每书一条位置”和“关窗拦截上线前保留防抖保存”，不延续旧方案的每视图位置。

## 概览：代码规模与 Top5 风险

规模统计按仓库当前文本读取计算，包含空行/注释，不包含 vendor、third_party、生成物或 JavaScript。
它不是实际可达代码量，也不是动态覆盖率。
本次先扫描 Dart 文件清单与跨模块调用/存储/异步入口，再重点阅读宿主位置、关闭、装载、
舞台、笔记/墨迹存储、撤销、缓存、翻译控制器和核心包导入边界；不声称逐行验证所有代码。
与 REVIEW-epub-bottom-up.md 的分工：不重复 WebView 路线论证；Q01–Q14 提供它未展开的
具体覆盖链与缺字段证据，Q15–Q25 补资源/存储/翻译/缓存/核心包边界。

| 范围 | Dart 文件数 | 文本行数 |
|---|---:|---:|
| app/lib | 175 | 110,278 |
| app/test | 280 | 47,351 |
| packages/notecraft_core/lib | 11 | 6,359 |
| app/lib/hybrid_main.dart | 1 | 24,043 |

宿主约占 app/lib 文本的 22%。另外几个大文件包括 proto/ink_pad.dart（5,272）、
reader/paged/paged_ink_layer.dart（4,099）、paged_text_selection.dart（3,640）、
paged_capture_layer.dart（2,964）。文件大小本身不构成 bug；风险取决于同一行为有多少写者。

Top5 风险，按处理顺序：

1. **阅读位置的权威不唯一**：按槽的平行数组、分别上报的页/Y、两条读档路径互相覆盖，违反每书一条位置的裁定。
2. **关窗写盘的生命周期未接全**：外壳已有 await 钩子，阅读器仍靠 dispose 发异步保存；不能因此先删 1.2s 兜底。
3. **不同装书路径的身份与默认值不一致**：副格用 book.key 读档，却用存储身份保存；不同 EPUB 分支清掉已读页号。
4. **异步结果缺少完整事务边界**：装书和翻译的慢请求均缺完整归属；缓存索引读改写也未串行，存在结果覆盖/索引漏项路径。
5. **回归网主要保护局部公式而非完整过程**：公式和数组测试不能证明开书、切书、关窗、混合双书的实际位置保持。

## 结构性问题

等级含义：**必须修**＝与 T05 验收或数据保护直接有关；**建议修**＝可独立改善、需排期；
**可不动**＝当前没有足够收益或已有明确取舍。等级不表示已在 Windows 复现。

### Q01 · 读档得到的新锚点被关闭旧书的路径清空 · 必须修

- **文件:行**：[app/lib/hybrid_main.dart:5302](https://github.com/SuperShook/notecraft-reader/blob/d43a842/app/lib/hybrid_main.dart#L5302)、5307、3911、3804。
- **现象**：_openEpubPaged 先读状态并设置 jumpPaperY，随后 _closeEpub 清这个共享输入；_loadBookData 又在发布舞台后重读位置。
- **为什么危险**：旧文档清理与新文档恢复写同一组字段，已读锚点不等于首帧实际使用锚点。单独把 await 提前仍不能保证完整恢复。
- **可增量的改法**：一次装载先在局部解码完整书状态；释放旧文档后一次发布文档/位置；删除笔记载入中的第二次位置恢复。先补非零 Y 的主书恢复用例。
- **运行时**：页内位置、第一帧和后续是否发生第二跳，待 Windows 验证。

### Q02 · 副格读写使用不同书身份 · 必须修

- **文件:行**：[app/lib/hybrid_main.dart:18904](https://github.com/SuperShook/notecraft-reader/blob/d43a842/app/lib/hybrid_main.dart#L18904)、3582、143；[app/lib/reader/notes/notes_wiring.dart:47](https://github.com/SuperShook/notecraft-reader/blob/d43a842/app/lib/reader/notes/notes_wiring.dart#L47)。
- **现象**：副格以 book.key 读 viewstate，保存以 notesBookKeyOf(book) 写；本地书的 key 与 local:<文件名> 不同。
- **为什么危险**：同一个文件可以写在一个键下、从另一个键读，且当作“没有记忆”。以 UI key 比较书也可能把不同本地文件当成同一本。
- **可增量的改法**：所有状态装载、保存和会话比较接收既有存储书身份；只统一调用入口，不顺手改文件名身份的历史取舍。
- **运行时**：内置书/本地书切换和恢复，待 Windows 验证。

### Q03 · 不同 EPUB 的装载分支无条件覆盖存档 · 必须修

- **文件:行**：[app/lib/hybrid_main.dart:18903](https://github.com/SuperShook/notecraft-reader/blob/d43a842/app/lib/hybrid_main.dart#L18903)、19001、19013。
- **现象**：先执行 _applyStoredStateToPane，非共享 EPUB 分支仍把页号设 0、缩放设 1、follows 设 true。
- **为什么危险**：该分支同时承载“开新书”和“开有存档的书”，后写默认值覆盖已读值。给每句加 if 会扩大已有分叉。
- **可增量的改法**：将合法默认值放在唯一解码入口；引擎分支只产生文档/目录，不写阅读位置。主书、共享 EPUB、异书 EPUB、PDF 共同使用完整装载结果。
- **运行时**：右格重开不同 EPUB 是否回第一页，待 Windows 验证。

### Q04 · 副格恢复遗漏 EPUB 页内 Y · 必须修

- **文件:行**：[app/lib/hybrid_main.dart:18833](https://github.com/SuperShook/notecraft-reader/blob/d43a842/app/lib/hybrid_main.dart#L18833)、18860、3638。
- **现象**：主书解码 epubAnchorY，副格的解码只处理页号、缩放和 pdfDoc。
- **为什么危险**：同一个存档字段在不同入口有不同含义；分页显示正常可能掩盖连续档的页内丢失。
- **可增量的改法**：删除副格专用字段枚举，共用一个完整 ReadingState codec 和一次投影入口；新增副格非零 Y 的存→读→首帧测试。
- **运行时**：副格页内恢复精度，待 Windows 验证。

### Q05 · 页与锚点不是同一次被接受的位置 · 必须修

- **文件:行**：[app/lib/reader/paged/paged_stage.dart:652](https://github.com/SuperShook/notecraft-reader/blob/d43a842/app/lib/reader/paged/paged_stage.dart#L652)、660、666、675；[app/lib/hybrid_main.dart:4481](https://github.com/SuperShook/notecraft-reader/blob/d43a842/app/lib/hybrid_main.dart#L4481)、4487。
- **现象**：Y 在 _programmatic 检查前回调；页号在检查后回调。同一次 row/offset 采样拆成两个宿主写者。
- **为什么危险**：可以接受新 Y 却拒绝新 page，书状态成为来自两次几何的组合。600ms 时间窗结束不表示程序落位已经变成用户滚动。
- **可增量的改法**：一次产生 page+anchor+zoom 与来源的事件；书状态唯一 commit 入口整体接收。来源来自动作生命周期，替换后删除旧双回调和不一致的闸门。
- **运行时**：等待后夹取、快速滚动和导航回报，待 Windows 验证。

### Q06 · 首帧恢复与导航共用第二次跳转 · 必须修

- **文件:行**：[app/lib/reader/paged/paged_stage.dart:464](https://github.com/SuperShook/notecraft-reader/blob/d43a842/app/lib/reader/paged/paged_stage.dart#L464)、850、885、1066。
- **现象**：LayoutBuilder 首帧已定位；initState 仍安排 _jumpToCurrent，该函数还包含 15%–85% 带与 30% 落点规则。
- **为什么危险**：精确恢复到视口顶部和让导航目标居于可读带是两个规格，后者可能改变前者刚算的 offset。不能用遮罩掩盖第二次移动。
- **可增量的改法**：恢复直接投影一次；导航用带规则；保留唯一 EpubViewport 坐标换算，不复制公式。
- **运行时**：非零 Y 开书第一行是否再移动，待 Windows 验证。

### Q07 · 读档“清空”不包含所有旧输入 · 必须修

- **文件:行**：[app/lib/hybrid_main.dart:3592](https://github.com/SuperShook/notecraft-reader/blob/d43a842/app/lib/hybrid_main.dart#L3592)、3638、3354、9061。
- **现象**：读档初始化页号、PDF anchor 和倍率，却不完整初始化 EPUB anchor、pending 集合与旧跳转输入；缺字段/无档会提前返回。
- **为什么危险**：新书的缺失字段可由上一本书的内存补齐，错误结果仍能编码并写盘。
- **可增量的改法**：从不可变的合法默认状态解码完整快照，禁止引用旧槽作为缺字段默认；测试无档、部分坏档、缺 anchor 和跨格式切书。
- **运行时**：旧 Y/pending 是否串书，待 Windows 验证。

### Q08 · 保存全局四槽表而不是当前书快照 · 必须修

- **文件:行**：[app/lib/hybrid_main.dart:3533](https://github.com/SuperShook/notecraft-reader/blob/d43a842/app/lib/hybrid_main.dart#L3533)、3558、3583；[app/lib/reader/reading_state.dart:31](https://github.com/SuperShook/notecraft-reader/blob/d43a842/app/lib/reader/reading_state.dart#L31)。
- **现象**：两个 writer 都把全局六组数组写入指定书的档；定义好的 ReadingState 仍未接线。
- **为什么危险**：书的存档混有别书槽内容，恢复依赖当时占哪个槽，违反“位置属于书”的新裁定。不能换个数组容器就称完成收敛。
- **可增量的改法**：内存按 bookKey 保留一条完整位置，显示槽仅投影；一个 codec 读旧数组格式，一个 writer 写该书快照。最终一次切换格式，不增加分阶段迁移写盘。
- **运行时**：左右换书、退出再进双书的记忆，待 Windows 验证。

### Q09 · 副格异步请求缺少会话身份 · 必须修

- **文件:行**：[app/lib/hybrid_main.dart:18892](https://github.com/SuperShook/notecraft-reader/blob/d43a842/app/lib/hybrid_main.dart#L18892)、18990、19035、19039、3357。
- **现象**：副格装书与目录 await 后只检查 mounted；_paneResetSuppressed 为共享可变开关。
- **为什么危险**：mounted 只证明宿主活着，不证明请求对应当前书；先发后到的请求可以覆盖较新的结果，finally 也会清别的请求使用的开关。
- **可增量的改法**：每次挂载书生成请求身份，各 await 后核对；局部结果一次发布，过期结果仅释放其自身资源。状态权威仍按书，装载请求属于挂载生命周期。
- **运行时**：慢 A、快 B 连续选书及同时操作两格，待 Windows 验证。

### Q10 · 保留右书退出只搬部分状态并复用旧比例 · 必须修

- **文件:行**：[app/lib/hybrid_main.dart:2901](https://github.com/SuperShook/notecraft-reader/blob/d43a842/app/lib/hybrid_main.dart#L2901)、2939、2964、2993、3390。
- **现象**：搬引擎、页号和 zoom 数组，但没有一起搬 EPUB/PDF anchor；_restoreScale 用进入前的单个值写全部槽；stage key 按槽命名。
- **为什么危险**：书实例已换到主格，位置投影仍可能来自旧槽；退出后的倍率也可能来自进入时另一书。不能继续增加“再搬一个字段”的补丁。
- **可增量的改法**：保留书会话及其完整书位置，搬同一渲染元素；退出按保留书当前倍率投影，不回放另一书的旧比例。
- **运行时**：右格激活、缩放后退出与混合格式组合，待 Windows 验证。

### Q11 · 模式切换依赖主书格式并跨槽修改 · 必须修

- **文件:行**：[app/lib/hybrid_main.dart:19231](https://github.com/SuperShook/notecraft-reader/blob/d43a842/app/lib/hybrid_main.dart#L19231)、19270、19287、19318、19330。
- **现象**：_setMode 用 _book.isPdf 决定格式分支；局部换档可能循环写所有倍率槽或 refit 多个 PDF controller，靠 _dualLayoutChanging 压住部分行为。
- **为什么危险**：混合双书不能由“主书是什么”回答另一书如何显示；布局切换与用户显式换档混在一个方法内。
- **可增量的改法**：将布局调整和显式换档拆成不同命令，按目标书及其投影计算。保留显式换档整页适配规则，替换完整后再删旧标志。
- **运行时**：EPUB/PDF 两种左右顺序，局部换档是否影响另一书，待 Windows 验证。

### Q12 · PDF 缩放监听仍查主 PDF 字段 · 必须修

- **文件:行**：[app/lib/hybrid_main.dart:12989](https://github.com/SuperShook/notecraft-reader/blob/d43a842/app/lib/hybrid_main.dart#L12989)、12992、3408、3420、3520。
- **现象**：PDF controller 的缩放回调用 _pdf == null 做门；输入新鲜度与恢复中的 bool 为全宿主共享。
- **为什么危险**：左书 EPUB 时 _pdf 可以为空，但右书 PDF 有效；任意一书刚输入可使别书观察值看似“用户操作”，一本书恢复可阻塞另一书采样。
- **可增量的改法**：回调绑定显式书/挂载身份，位置事件来源归该书的动作；不要给主字段检查再加格式特例。
- **运行时**：左 EPUB 右 PDF 缩放、两个 PDF 交错恢复，待 Windows 验证。

### Q13 · 关窗异步 flush 未接已存在的关闭拦截 · 必须修

- **文件:行**：[app/lib/hybrid_main.dart:2629](https://github.com/SuperShook/notecraft-reader/blob/d43a842/app/lib/hybrid_main.dart#L2629)、3366、3504；[app/lib/win/window_shell_io.dart:53](https://github.com/SuperShook/notecraft-reader/blob/d43a842/app/lib/win/window_shell_io.dart#L53)、66、79、105、138。
- **现象**：外壳已有 setPreventClose(true)/onWindowClose/beforeClose，但阅读器未注册 windowShellSetBeforeClose；dispose 发 unawaited flush。
- **为什么危险**：接口存在不代表阅读器挂了钩子；销毁后 Future 是否完成不能保证。3s timeout 会放行关闭，也需日志证明结果。
- **可增量的改法**：在阅读器生命周期注册已有 await flush 钩子，保存成功/失败/超时有结果日志；先通过 X/Alt+F4/立即关闭的 Windows 验证，再按裁定降级或移除 1.2s 兜底，更新 AGENTS §3 例外。
- **运行时**：关闭前最后位置是否保存、失败是否可解释，待 Windows 验证。现有防抖暂时必须保留。

### Q14 · 单页舞台缺少完整页内位置接口 · 必须修

- **文件:行**：[app/lib/hybrid_main.dart:4509](https://github.com/SuperShook/notecraft-reader/blob/d43a842/app/lib/hybrid_main.dart#L4509)；[app/lib/reader/paged/paged_stage.dart:1275](https://github.com/SuperShook/notecraft-reader/blob/d43a842/app/lib/reader/paged/paged_stage.dart#L1275)、1317、1367。
- **现象**：PagedPageStage 自持 ScrollController，但公开参数没有与连续舞台对应的初始页内 anchor/完整位置观察回调。
- **为什么危险**：放大后仍能纵向滚动，只记页号无法覆盖这一档的书位置；只修 PagedScrollStage 将留下同一用户行为的另一条链。
- **可增量的改法**：为两种舞台接同一位置契约，保留各自翻页/滚轮策略；新增非连续档放大后滚到下半页、关开恢复测试。
- **运行时**：单页/双页一屏档页内位置，待 Windows 验证。

### Q15 · 墨迹读取失败被永久记为已读 · 建议修

- **文件:行**：[app/lib/hybrid_main.dart:18808](https://github.com/SuperShook/notecraft-reader/blob/d43a842/app/lib/hybrid_main.dart#L18808)、18813、18822。
- **现象**：开始读取前 _inkBooks.add；异常被吞，图片读失败存空列表。
- **为什么危险**：之后同书读取会被缓存门挡住，暂时失败与真正空数据不可区分。是否会覆盖原存档需结合写盘许可单独检查。
- **可增量的改法**：区分未读/读取成功/读取失败；成功后标记已读；失败日志与重试入口明确，保证未成功读取的数据不写空覆盖。与 T05 分开提交。
- **运行时**：模拟读错后再次加载与保存，待 Windows 验证。

### Q16 · 值对象的合法性未形成同一契约 · 建议修

- **文件:行**：[app/lib/reader/reading_state.dart:69](https://github.com/SuperShook/notecraft-reader/blob/d43a842/app/lib/reader/reading_state.dart#L69)、93、123；[app/lib/reader/epub/epub_viewport.dart:48](https://github.com/SuperShook/notecraft-reader/blob/d43a842/app/lib/reader/epub/epub_viewport.dart#L48)、53、65。
- **现象**：PDF Offset 只判 null 不判有限；JSON 根据 anchor 外形推 kind；toJson 会强制解引用 doc；EpubViewport 可把无穷 zoom 当 usable，clamp 的 pageHeight 未完整验证。
- **为什么危险**：接线后“不抛/合法”的承诺仍依赖调用顺序与输入巧合，坏值可进入矩阵。当前这是未接线模块的边界风险，不是已复现生产 bug。
- **可增量的改法**：只留一套 normalize/validate，codec 和投影共用；加非有限 doc/zoom、kind 冲突和坏高度的输入测试，不修改已有正文区坐标公式。
- **运行时**：接线后错误档的降级显示，待 Windows 验证。

### Q17 · 决策说明与生效调用链失配 · 建议修

- **文件:行**：[app/lib/legacy/epub_engine/README.md:3](https://github.com/SuperShook/notecraft-reader/blob/d43a842/app/lib/legacy/epub_engine/README.md#L3)；[app/lib/hybrid_main.dart:74](https://github.com/SuperShook/notecraft-reader/blob/d43a842/app/lib/hybrid_main.dart#L74)、75、5256；[app/pubspec.yaml:24](https://github.com/SuperShook/notecraft-reader/blob/d43a842/app/pubspec.yaml#L24)、31、73；[app/vendor/pdfrx/lib/src/widgets/pdf_viewer.dart:906](https://github.com/SuperShook/notecraft-reader/blob/d43a842/app/vendor/pdfrx/lib/src/widgets/pdf_viewer.dart#L906)。
- **现象**：legacy README 称“不再参与构建”，入口实际调用该引擎；pubspec:30 称 vendor 只改回调时长、:46 称不用 PdfViewer，但宿主使用 viewer，vendor:906 保留了手柄启用时的拖选回调。AGENTS 的 handles=false 与宿主 true+vendor 回调组合也不一致。
- **为什么危险**：下一人会删活代码、换成上游包或只翻开关而破坏桌面拖选。文档冲突不能由审查人擅自选一边改实现。
- **可增量的改法**：另做文档对齐提交，列活跃入口/补丁索引/已有用户裁定；引擎升级和选择行为更改单独核准并验证。
- **运行时**：任何 vendor 升级后的拖选/手柄回归，待 Windows 验证。

### Q18 · 单个宿主同时拥有保存与引擎资源生命周期 · 建议修

- **文件:行**：[app/lib/hybrid_main.dart:2658](https://github.com/SuperShook/notecraft-reader/blob/d43a842/app/lib/hybrid_main.dart#L2658)、2939、3668、5256、18892。
- **现象**：开关书、关窗写盘、异步排版、另一格资源复用和 UI setState 均在同一个 State。
- **为什么危险**：调整一条恢复路径会同时碰数据键、dispose 与界面发布，检查边界跨几千行。仅搬方法或拆为多个 part 文件没有减少写者。
- **可增量的改法**：先完成 T05 每书位置入口，再依次抽装载事务、按书保存服务和导航动作；每步删除原宿主的对应写者，依赖只传显式书身份和完整值。
- **运行时**：每步开书/换书/退出后资源与位置，待 Windows 验证。

### Q19 · 翻译结果与 clear 没有请求归属边界 · 建议修

- **文件:行**：[app/lib/reader/assistant/assistant_panel.dart:77](https://github.com/SuperShook/notecraft-reader/blob/d43a842/app/lib/reader/assistant/assistant_panel.dart#L77)、103、108、114、128；[app/lib/hybrid_main.dart:1496](https://github.com/SuperShook/notecraft-reader/blob/d43a842/app/lib/hybrid_main.dart#L1496)。
- **现象**：translate 每次先写共享 source，再 await 请求；进度与完成回调不核对请求身份。clear 只清字段，换设置只丢弃旧控制器引用。
- **为什么危险**：慢 A、快 B 反序完成时，A 可以覆盖 B 的结果；clear 后旧请求仍能更新状态。新控制器引用也不等于旧请求已经停止。
- **可增量的改法**：控制器一次请求持有不可变输入、provider/语言快照和请求序号；进度/结果只有当前请求能发布。clear/dispose 使请求失效，传输层有取消能力时再取消实际 HTTP；补 Completer 控制的反序完成和清空用例。
- **运行时**：快速换选区、语言、关闭侧栏后的结果与额度消耗，待 Windows 验证。

### Q20 · 翻译缓存键没有覆盖决定译文的配置 · 建议修

- **文件:行**：[app/lib/reader/lookup/caching_provider.dart:58](https://github.com/SuperShook/notecraft-reader/blob/d43a842/app/lib/reader/lookup/caching_provider.dart#L58)、61、75；[app/lib/reader/lookup/providers/ai_translate.dart:126](https://github.com/SuperShook/notecraft-reader/blob/d43a842/app/lib/reader/lookup/providers/ai_translate.dart#L126)、128、137、166；[app/lib/reader/lookup/fallback_provider.dart:20](https://github.com/SuperShook/notecraft-reader/blob/d43a842/app/lib/reader/lookup/fallback_provider.dart#L20)。
- **现象**：键仅含 inner.id、目标语言和文本；不同 AI 模型/端点/提示词均返回 id=ai，from 也未入键。宿主包裹的降级链 id 仍由这些 id 组成。
- **为什么危险**：用户换模型或提示词后同一段可能命中旧译文，难以比较新配置；指定不同源语言也可能共用结果。稳定文本哈希解决不了配置身份缺失。
- **可增量的改法**：提供不含密钥的缓存配置指纹（服务、模型、端点标识、提示词版本、源/目标语言），由 provider 构造处一次生成；旧缓存兼容读或一次失效，不把 token 放入键。补同文异配置不命中的测试。
- **运行时**：切换 AI 预设/自定义模型后重译，待 Windows 验证。

### Q21 · 七天 TTL 只约束内存，不约束磁盘 · 建议修

- **文件:行**：[app/lib/reader/lookup/caching_provider.dart:30](https://github.com/SuperShook/notecraft-reader/blob/d43a842/app/lib/reader/lookup/caching_provider.dart#L30)、81、89、93、127、134。
- **现象**：磁盘 encode 不存时间，decode 成功即重新 _remember 为现在；内存过期后可以马上从同一磁盘条目恢复。头部称 LRU，实际 _remember:119 是 FIFO。
- **为什么危险**：跨会话缓存事实上不会按七天过期，连内存过期也可被旧磁盘刷新；文档与实际策略不一致。FIFO 本身可不动，不值得为名字重写缓存。
- **可增量的改法**：磁盘信封带版本与 createdAt，命中统一检查原时间；旧无时间条目只失效一次。注入时钟测试边界，先修有效期，单独把 LRU 注释改成 FIFO。
- **运行时**：跨会话过期缓存与重翻行为，待 Windows 验证。

### Q22 · 缓存索引的读改写与清空未串行 · 建议修

- **文件:行**：[app/lib/hybrid_main.dart:1549](https://github.com/SuperShook/notecraft-reader/blob/d43a842/app/lib/hybrid_main.dart#L1549)、1552、1554、1568、1585、1597。
- **现象**：每次先写条目，再读取整张索引并追加后写回；clear 也独立遍历/删除索引，没有与正在写的请求协调。
- **为什么危险**：两请求都读到旧索引后，各写一份可丢另一条 key；条目还在但清缓存和 500 条上限再也找不到它。清空期间写入也可能重新留下旧结果。
- **可增量的改法**：把条目写入/索引维护/clear 收进同一个缓存服务的串行队列，clear 同时推进缓存代数，拒绝旧请求回填；失败不谎报已清空。用可阻塞 NotesKv 测两写和清空交错，不增加新存储系统。
- **运行时**：多段请求与设置中清缓存交错，待 Windows 验证。

### Q23 · 文本清洗后，分片又能切出孤立代理项 · 建议修

- **文件:行**：[app/lib/reader/lookup/paragraph_translate.dart:85](https://github.com/SuperShook/notecraft-reader/blob/d43a842/app/lib/reader/lookup/paragraph_translate.dart#L85)、96、97、98、161；[app/lib/reader/assistant/assistant_panel.dart:80](https://github.com/SuperShook/notecraft-reader/blob/d43a842/app/lib/reader/assistant/assistant_panel.dart#L80)；[app/lib/reader/lookup/fallback_provider.dart:32](https://github.com/SuperShook/notecraft-reader/blob/d43a842/app/lib/reader/lookup/fallback_provider.dart#L32)。
- **现象**：清洗保留合法 emoji，但长句按 UTF-16 substring 的 maxChars 边界硬切，边界可能落在一对代理项中间；maxChars 也没有入口合法性检查。
- **为什么危险**：分片产生的两个半字符会在降级入口清洗时各被丢弃；maxChars=0 的 while 不前进。已有汉字长句测试不覆盖这些输入。
- **可增量的改法**：唯一分片入口拒绝非正 maxChars，截断点避开代理项对；保持段号/换行语义。补 emoji 正好跨界、连续 emoji、非法长度用例，不改变正常翻译提示词。
- **运行时**：长文本含 emoji 的译文与原文完整性，待 Windows 验证。

### Q24 · KV 写入返回值没有进入保存成功契约 · 必须修

- **文件:行**：[app/lib/reader/notes/notes_store.dart:133](https://github.com/SuperShook/notecraft-reader/blob/d43a842/app/lib/reader/notes/notes_store.dart#L133)、135、139、141；[app/lib/hybrid_main.dart:3549](https://github.com/SuperShook/notecraft-reader/blob/d43a842/app/lib/hybrid_main.dart#L3549)、3550。
- **现象**：PrefsNotesKv await setString/remove，但不处理其 bool 返回值；上层 Future<void> 完成后即可记录 PANE-SAVE。
- **为什么危险**：若后端以 false 表示失败而非抛异常，上层无法区分成功与失败。关闭钩子 await 完成也不足以证明最后一份位置已保存。不能把 await 完成称为介质持久化保证。
- **可增量的改法**：在唯一 KV 适配器将 false 转成可识别的失败结果/异常；writer 仅成功后清脏版本，错误进入关闭/保存日志。用返回 false 的后端测试，不为了通过测试改变 Windows 存储逻辑。
- **运行时**：实际 SharedPreferences 平台返回行为、读回与关闭失败日志，待 Windows 验证。

### Q25 · 核心包的严格导入仍会截断小数页号 · 建议修

- **文件:行**：[packages/notecraft_core/lib/src/reading_copy.dart:123](https://github.com/SuperShook/notecraft-reader/blob/d43a842/packages/notecraft_core/lib/src/reading_copy.dart#L123)、522、524、553、568；[packages/notecraft_core/lib/src/models.dart:228](https://github.com/SuperShook/notecraft-reader/blob/d43a842/packages/notecraft_core/lib/src/models.dart#L228)。
- **现象**：_requireInt 对任意 num 调 toInt，因此 page=1.9 变成 1；矩形只校验列表至少四项和数值类型，不校验有限值/尺寸有效性。
- **为什么危险**：格式声称严格拒绝坏几何，但无效数据可变成一个能导入的错误位置；这与 T05 运行时问题分开，是核心包再次接入时的输入边界。
- **可增量的改法**：在阅读副本边界定义整值、页号范围与有限几何校验；按既有 Rect4 口径决定零尺寸/负值，不改全库的历史 codec。先补小数页号、极大数值、坏矩形的拒绝与原库不变测试。
- **运行时**：app/lib 未检出 importReadingCopy 调用，不能把它算作 hybrid_main 已复现的阅读器 bug；核心包接入后的导入行为待 Windows 验证。


## 死代码与遗留开关清单

“应删”表示满足替代路径与测试前提后删除，本报告不执行删除。不能按变量名字把活跃保护当死代码。

| 符号与文件:行 | 当前作用或静态证据 | 处置与删除影响 |
|---|---|---|
| _programmatic，paged_stage.dart:974 | 初始 true，按下/普通滚轮置 false；用于拒绝页号，未同样拒绝 Y。 | 由完整事件来源和恢复生命周期替换后删；直接删会放开程序位置回写。不是无用变量。 |
| _landingRecently/_lastLandAt，paged_stage.dart:982 | 600ms 闸门；首帧和导航更新时间。 | 替换来源契约后删时间窗；不能通过加长时间来修，也不能先删而让中间帧入档。 |
| _dualLayoutChanging，hybrid_main.dart:3383 | 禁止布局期间采样/跳页/归比例，有多处真实读点。 | 把布局与显式模式动作拆开后删；先删会让旧 _setMode 的 refit/清状态重新执行。 |
| _paneResetSuppressed，hybrid_main.dart:3357 | 按存档抑制部分默认值，装书期间全局共享。 | 共用完整快照装载后删；先删会让现有 PDF/共享 EPUB 分支清掉读档结果。异书 EPUB 已没有同样门。 |
| _dualKeepEpubY，hybrid_main.dart:3381 | 从 anchor 采样并写 jumpPaperY，之后清空。 | 删除布局中的重复落位机制时一起删；不是只读日志的死字段。 |
| _dualKeepScale，hybrid_main.dart:3378 | 本字段写入、日志打印、清空；实际回放另走 _dualModeMemo。 | 可在日志换成完整书状态后删除此冗余缓存，不要把 _dualModeMemo 的旧行为顺带删掉。 |
| _dualKeepDoc，hybrid_main.dart:3382 | 检索仅见声明、日志读和清为 null，未见写入实际文档锚点。 | 建议移除冗余诊断字段；它目前不能证明 PDF 锚点已采样。不要同时删除真实 _pdfDocAnchor。 |
| _currentPdfTop，hybrid_main.dart:3428；_pdfLiveCol，:3447 | app/lib 全局检索未见调用，只有定义。 | 建议删未使用 helper；删除前在最终提交再全局检索，防止同期协作者新增调用。 |
| _keepPage | 当前 app/lib 未找到这个精确符号。 | 不虚构删除任务；旧文档提及不等于生效代码。 |
| keepPage，hybrid_main.dart:19236 | _setMode 的局部值，被收拢算法使用。 | 活代码；需要拆模式语义，不可按与 _keepPage 名字相似就删除。 |
| _pendingKeepZoom/_pendingAnchorRestore/_restoreToken | 当前 app/lib 检索未找到这些精确符号。 | 旧失败方案已不在这一基线，不能反复提出“删旧机制”而不检查实际存在性。 |
| _viewSaveTimer，hybrid_main.dart:3365 | 1.2s 防抖兜底。 | **现在保留**；关窗拦截接线及 Windows 验证之后再降级/移除，按 D02 更新例外。 |
| _pdfDocSaveTimer，hybrid_main.dart:3360 | PDF 700ms 保存，与另一个 timer 共用 writer。 | 可以最终收成一条保存调度，但不能在关闭保护完成前一起取消兜底。 |
| _pdfDocRestoring/_pdfSyncing，hybrid_main.dart:3354、1960 | 防止自己的矩阵改动触发采样或缩放回写。 | 恢复状态需按书/挂载隔离；同步重入防护仍有作用，不宜一概删除。 |
| _epubJumpPaperY，hybrid_main.dart:9055 | 导航与恢复共同使用的一次性输入。 | 分离恢复投影和导航目标后收敛，导航目标消费后清空；不能把永久书 anchor 一起清掉。 |

## 测试缺口

本节通过阅读测试与搜索入口形成，不是执行结果。已有 280 个文件不等于下列路径已覆盖。

| 关键路径 | 已有测试证据 | 仍缺的行为测试 |
|---|---|---|
| 位置换算 | epub_viewport_test.dart:13 的逆运算、:26 的倍率往返；paged_stage_geometry_test 的行步进。 | 读档非零 Y→关闭旧书→发布→首帧→稳定帧的完整链；首末页/缩放/双页边界；首帧尺寸为零不消费恢复。 |
| 上报仲裁 | paged_zoom_anchor_test.dart:111 验证滚动通知；未检出对 _programmatic/_landingRecently 的直接契约断言。 | 恢复/夹取不 commit；真实立即滚动能接管；一次 page/Y/zoom 同源；等待超过旧 600ms 仍不接受程序夹取。 |
| 存档往返 | reading_state_test.dart:6、:22 验证未接线值对象；:47 测坏 JSON。 | 宿主当前数组 codec 的存→读与默认值；两条装书入口同一结果；本地书存储键；失败写盘与旧请求不能覆盖新书。 |
| 双书与模式 | dual_book_view_mode_test.dart:17 测 memo，:97 是源码字符串守卫；dual_book_stamp_test 测摘要；reader_view_slots_test 测数组函数。 | EPUB/EPUB、PDF/PDF、两种混合左右顺序；激活右书退出；同书投影按新裁定共享权威位置；跨书操作互不改另一书。 |
| 单页舞台页内滚动 | paged_stage_geometry_test.dart:405 证明高纸可滚；PagedPageStage 控制器测试没有持久化入口。 | 非连续档放大后页中/页下恢复；单页与双页各验证。 |
| 异步装书 | 相关入口搜索未发现 _loadBookIntoPane 的慢 A/快 B 完整测试。 | 两请求反序完成、同时两书装载、过期目录和 dispose 不影响新会话；恢复期间用户操作接管。 |
| 关闭持久化 | 未检出阅读器注册 beforeClose 的测试；page_zero_and_focus_test 主要是文案/源码守卫。 | X、Alt+F4、标题栏关闭经过同一 flush；1.2s 内关闭保存最新完整位置；超时/失败与真正销毁顺序。 |
| 数据读失败 | 墨迹有 store/codec 测试，但宿主 _loadInkForBook 先标已读的失败重试缺少闭环。 | 读取失败后可重试，未成功读不写空数据，另一书正常保存不受影响。 |

旧“每个槽独立记忆”的测试应明确标注其所测是旧数组 helper；T05 接新裁定时，
不能把这些 helper 测试全绿当成“每书一条位置已完成”。需要新增按书身份的 commit 与投影测试，
两本书互不污染，而同一本书多个布局不各存一个位置。

| 非位置路径 | 已有测试证据 | 仍缺的测试 |
|---|---|---|
| 翻译请求归属 | assistant_panel_test.dart:60 的 clear 测试在翻译完成后执行。 | 慢 A/快 B、clear/dispose 发生于请求中；进度/结果只能归当前请求。 |
| 缓存身份/过期 | cache_key_test.dart、caching_glossary_test.dart 测同文命中与稳定哈希。 | 同文异模型/提示词/源语言；磁盘旧时间不能被内存重新记为现在。 |
| 缓存索引 | 缓存装饰器测试未覆盖宿主 _transCacheWrite 的多请求索引。 | 两次 write 与 clear 交错；不留索引外条目、旧请求不回填。 |
| 长文本 | paragraph_translate_test.dart:54 的无标点硬切；sanitize_text_test.dart 保留成对 emoji。 | 先清洗后分片在 emoji 中间截断；maxChars 非正不阻塞。 |
| 保存结果与导入边界 | NotesKv 内存测试、核心包导入测试有合法往返/坏 JSON。 | 平台适配器 false 返回值；小数页号/无效几何拒绝且原库不变。 |

## 不建议动的地方

1. **擦除判据的实心绘制与最小墨分辨率**（reader/paged/paged_ink_layer.dart:1061、1070、1090）：
   这里看着有两遍渲染和独立画笔路径，但别碰，因为显示纹理/透明度与“剩不剩墨”的判据必须分开；
   至少 2px 墨宽和 256px 上限已有最小墨回归。修改需单独像素测试，不属于位置重构。
2. **Picture/Paragraph 引用释放纪律**（reader/paged/paged_picture_cache.dart:24、102、150；
   legacy/epub_engine/epub_layout.dart:221）：这里看着“淘汰不 dispose”像泄漏，但别直接改，
   因为已挂载画面仍持有绘制引用；缓存有预算/条数与 layoutSeq。先量化内存与所有权，不能在 T05 强制释放原生对象。
3. **pdfrx 手柄与拖选组合**（hybrid_main.dart:21696；vendor/pdfrx/lib/src/widgets/pdf_viewer.dart:906）：
   这里看着与 AGENTS 的 false 冲突，但别只翻开关或换回上游，因为当前原生手柄依赖 vendor 保留拖选回调；
   先核对台账 R27/R28 与 vendor 拖选源码，改变行为需另行裁定及 Windows 真鼠标回归。
4. **输入框撤销与文档撤销的边界**（hybrid_main.dart:18538、22607；reader/history/global_undo.dart:5）：
   这里看着有多个焦点守卫，但别把 Ctrl+Z 统一劫持到全局栈，因为输入法组合/控件编辑归 Flutter；
   改名等只在提交时记一次文档动作。阅读位置不进入全局撤销栈。
5. **图片锁定/抬层的现有命中与绘制链**（hybrid_main.dart:4816；reader/paged/paged_capture_layer.dart；台账 R03/R06/R25/R28）：
   这里看着 pointer-down 与外层 tap 各有处理，但别为了“简化”随意删一个，
   因为它们属于同一手势的不同路由；截图和插图真实绘制层不同，副本/表序不能互换。T05 不改变图片交互。
6. **本地书按文件名的存储身份取舍**（reader/notes/notes_wiring.dart:47）：
   这里看着同名文件会撞，但别顺手换成大小/哈希，因为用户已接受同名取舍并要求改内容后仍认同一本书；
   T05 只统一使用既有 key，不迁移批注历史。
7. **1.2s 防抖保存兜底**（hybrid_main.dart:3365）：这里看着违反“最后一次性保存”，但现在别删，
   因为用户 D02 明确要求先上线关闭拦截；只有接线、真实关窗和日志证明成立后才可移除。

新增 Ctrl+C 复制选区（hybrid_main.dart:22447，R44）和常开语义树（:157，R45）也是已接入行为；
不能用旧基线覆盖。取词语义树的性能若要调整应单独测量，不在 T05 顺手关闭。

T07 仅交付风险与边界，不宣布任何问题已修复。T05 代码需另行追加 Rxx、补实际测试名与
“待 Windows 验证点”；Windows 最终验收按用户/同事提供的真实输入及日志完成。
