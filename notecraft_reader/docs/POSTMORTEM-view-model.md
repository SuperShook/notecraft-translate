# 视窗模型重构失败复盘（2026-11-17）

## 结论：`_dualBook` 不能改成派生 getter

### 为什么

有 **4 个访问器**依赖它，全是「按格取实例」：

```dart
PdfBookSource? _pdfOf(int pane)      => _dualBook ? _pdfByPane[pane] : _pdf;
Uint8List?    _pdfBytesOf(int pane)  => _dualBook ? _pdfBytesByPane[pane] : _pdfBytes;
EpubBookSource? _epubOf(int pane)    => _dualBook ? _epubByPane[pane] : _epubBook;
bool get _activePaneIsPdf            => _dualBook ? ... : _book.isPdf;
```

### 事故链

进双书的代码顺序（`_toggleDualBook`）：

```dart
setState(() { _dualBook = true; ... });        // ① 先设开关
if (_epubPaged) { _epubByPane[0] = _epubBook; } // ② 再登记每格实例
if (!_dualBookSilent) unawaited(_pickSecondBook()); // ③ 第二格异步装
```

**旧代码**：`_dualBook` 是普通 bool，① 里设 true 后**同一帧内** ② 就登记完，
重建时 `_epubOf(0)` 有值。

**我改成派生 getter 后**：`_dualBook` 的值取决于 `_splitter.children.length >= 2`，
而 `addChild` 在 ① 里 —— 值变 true 的**时机变了**，② 的登记错过重建窗口。

结果：`_epubOf(0)` 和 `_epubOf(1)` 都返回 null ⟹ 两格都显示「正在打开…」
⟹ 阅读区空白、书名错位、视窗乱跳。

## 教训（三条）

### 1. 派生 getter 不是无条件的改进

派生的好处是「不可能不同步」，代价是**时机由派生源决定**。
当原字段的赋值时机被下游依赖时（这里 `_epubByPane` 的登记依赖 `_dualBook` 变 true
的那一帧），派生会**静默改变行为**。

### 2. 迁移期「双写」比「派生」安全 —— 前提是能保证同步

双写：两套状态，漏同步就崩（我第 3 次尝试时崩了）。
派生：一套状态，但时机变了（我第 4 次尝试时崩了）。

**两者都有坑。真正的解法是「一次性替换 + 完整回归」，不是逐批迁移。**

### 3. 我反复失败的方法论原因

我一直在**三套状态并存**（`_mode` / `_dualBook` / `_splitter`）的情况下逐批迁移。
每切一处都要保证三者同步 **且时机不变**。这个约束太强，逐批做必然出错。

## 正确的做法（如果还要做）

**一次性替换，不留过渡态**：

1. 先写完整的**行为快照测试**（进双书 / 退双书 / 进拆分 / 退拆分 / 四格），
   断言「哪一格显示哪本书、页号是多少、视窗树长什么样」。
2. 一次性删掉 `_mode` / `_dualBook` / `_paneInnerMode`，只留 `_splitter`。
3. 182 处一次改完，跑快照测试。
4. 快照全绿才算成功。

**没有快照测试就做这个重构，等于闭眼改核心状态。** 这是我这几轮最大的失误。

## 已保留的真修（与视窗模型无关，都验证过）

| commit | 内容 |
|---|---|
| `885a140` | 每格 ClipRect，根治纸溢出到邻居格 |
| `3d66c30` | 分隔比例持久化（照 QSplitter::saveState） |
| `470b2cb` | 19 处重复判据收成 `_activePaneIndex` |
| `3989e85` | 页号存档不再双写（修掉真实脏数据） |

## 已回退（在 stash `wip-view-tree` 里）

递归树模型 + 逐批切读 + 派生 getter —— 全部回退到 `4e83265`。