// rec 输出类别表的下标约定（PaddleOCR CTCLabelDecode 的三段式）。
//
//   0                        = blank
//   1..dictLength            = keys 文件里的字符（ppocrv4_dict.txt 实测 6623 个）
//   dictLength+1（= 6624）    = 空格
//
// 空格不在 keys 文件里：PaddleOCR 在解码前把 " " 追加到字符表末尾
// （use_space_char=True，见 rapidocr_onnxruntime/ch_ppocr_rec/utils.py 的
// insert_special_char(character_list, " ", len(character_list))），v4 rec 模型
// 的输出维度因此是 6625 而不是 6624。漏掉这一段就等于把**所有词间空格**丢掉
// （英文 "political geography" 会变成 "politicalgeography"，复制/搜索全废）。
library;

/// 空格在 rec 输出类别表里的下标；-1 表示这份模型/字典没有独立空格类。
///
/// 只在类别数正好等于「字典 + blank + 一个空格」时才认：换模型、或换成
/// 自带空格的字典时，不会把别的类错认成空格。
int recSpaceClassIndex(int classCount, int dictLength) =>
    classCount == dictLength + 2 ? dictLength + 1 : -1;
