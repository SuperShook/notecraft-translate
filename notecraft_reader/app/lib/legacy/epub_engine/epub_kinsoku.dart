// Notecraft · 中文行首 / 行末禁则（kinsoku）
//
// 为什么要有这一层：EPUB 排版按字宽累加算断点，断点落在哪就断在哪，于是
// 「。」「）」这类字会掉到行首、「「」「（」会留在行末。中文排版里这两种都
// 是禁则（行首禁则 / 行末禁则）。这里只提供「两个字符之间能不能断」的判据
// 和「把断点挪一下」的纯函数，什么时候调用由排版器决定（**当前未接线**）。
//
// 为什么不引第三方包：规则本身是两张死表加一次最多挪两格的调整；换来的
// 是一个钉不住的依赖。
//
// 为什么最多挪 2 个字：连续禁则（「。。，」）会越挪越长，一路挪下去等于
// 把整行挤没。挪到上限就认输，剩下的交给排版器兜底 —— 宁可这一行短一点，
// 也不要无限回退。
//
// 下标语义：按 UTF-16 code unit 计，和排版层的字符下标一致（中文标点都在
// BMP 内，不会遇到代理对）。

/// 行首禁则：这些字符不允许出现在行首。
///
/// 违反了就把断点往后挪一格，让它留在上一行。
const Set<String> kNoLineStart = <String>{
  '、', '。', '，', '．', '：', '；', '！', '？',
  '）', '」', '』', '】', '》', '〉',
  '…', '‥', 'ー', '々', 'ゝ', 'ゞ', '・',
};

/// 行末禁则：这些字符不允许留在行末。
///
/// 违反了就把断点往前挪一格，让它带到下一行去。
const Set<String> kNoLineEnd = <String>{
  '（', '「', '『', '【', '《', '〈',
};

/// 一次最多挪几个字。连续禁则挪到这里就停，不再往回/往前追。
const int _kMaxShift = 2;

/// [prevChar]（上一行最后一个字）与 [nextChar]（下一行第一个字）之间能不能断。
///
/// 两侧传空串表示「那边没有字」（行首 / 文末），此时那一侧的禁则不成立。
bool canBreakBefore(String prevChar, String nextChar) {
  // 行首禁则：下一个字不能落在行首。
  if (kNoLineStart.contains(nextChar)) return false;
  // 行末禁则：上一个字不能留在行末。
  if (kNoLineEnd.contains(prevChar)) return false;
  return true;
}

/// 把断点 [breakIndex] 挪到不违反禁则的位置，最多挪 [_kMaxShift] 个字。
///
/// [breakIndex] 是字符下标：`[0, breakIndex)` 是上一行，
/// `[breakIndex, end)` 是下一行。越界先夹紧到 `[0, text.length]`；
/// 夹到 0 或 text.length 时本来就没有下一行或上一行，直接返回原值。
///
/// 顺序：先看行末禁则（往前挪），再看行首禁则（往后挪），挪一格算一格。
/// 两张表互不相交，所以挪一格不会立刻又触发另一条规则；上限仍然兜住死循环。
int adjustBreakIndex(String text, int breakIndex) {
  var index = breakIndex;
  if (index < 0) index = 0;
  if (index > text.length) index = text.length;

  var shifted = 0;
  while (shifted < _kMaxShift && index > 0 && index < text.length) {
    if (kNoLineEnd.contains(text[index - 1])) {
      // 前引号不能留行末：挪到它就当行首。
      index -= 1;
      shifted += 1;
      continue;
    }
    if (kNoLineStart.contains(text[index])) {
      // 句号不能落行首：留在上一行。
      index += 1;
      shifted += 1;
      continue;
    }
    break;
  }
  return index;
}
