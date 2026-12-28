# 查词 / 翻译：可选引擎清单（轻量优先，不用本地词库）

> 用户要求（2026-11-13）：不要本地词典；优先第三方免费；可以自己写爬虫；
> 必要时"叫用户手动登录一次，之后用他的账号查"。
> 本文只列**可落地**的选项与代价，最后给推荐顺序。

## 一、Dart 侧现成的包

| 包 | 服务 | 需要 key？ | 备注 |
|---|---|---|---|
| [`translator`](https://pub.dev/packages/translator) | Google 翻译（免费通道） | ❌ 不需要 | 纯 Dart，最省事；非官方通道，可能被限流 |
| [`deepl_dart`](https://pub.dev/packages/deepl_dart) / [`deepl`](https://pub.dev/packages/deepl) | DeepL | ✅ 需要（免费档 50 万字符/月） | 质量最好；免费 key 需注册 |
| [`difyz9/baidu_translate`](https://github.com/difyz9/baidu_translate)（GitHub，非 pub） | 百度翻译 | ✅ appid + 密钥（免费额度） | 可直接 copy 一个文件级实现 |
| — | 有道 | ✅ 智云 appkey（免费额度） | 官方 API 稳定；非官方还有免 key 的 suggest 接口 |
| — | 欧路词典 | ✅ 个人 token（[OpenAPI](https://my.eudic.net/OpenAPI/Doc_Index)） | 见下方"桥接" |
| — | 金山词霸 | ✅ 免费 key（申请） | 词典数据质量好 |

## 二、免 key 的接口（爬/半官方，随时可能变）

| 能力 | 端点 | 类型 | 难度 |
|---|---|---|---|
| 英文查词 | `https://dict.youdao.com/suggest?num=5&doctype=json&q=<word>` | JSON | 低（~60 行） |
| 英文查词（备） | `https://cn.bing.com/dict/search?q=<word>` | HTML | 中（正则，改版会坏） |
| 整句翻译 | `https://translate.googleapis.com/translate_a/single?client=gtx&sl=auto&tl=zh-CN&dt=t&q=<text>` | JSON | 低（国内需代理） |
| 中文查字 | `https://www.zdic.net/hans/<词>` | HTML | 中 |

## 三、"桥接本机应用"（用户最想要的轻方案）

欧路词典官方提供 **URL Scheme**（[文档](https://docs.eudic.net/1/jin-jie-gong-neng/url-scheme)），
可以直接把词丢给用户已安装的欧路，**不用爬、不用 key、不碰账号**：

```
eudic://dict/<word>
```

同类可桥接：GoldenDict（命令行 `goldendict.exe "word"`）、灵格斯、有道客户端。
实现方式：`ExternalAppProvider`，命令模板由用户在设置里填（`%s` 占位），
`Process.start` 调起；查不到时退化成"复制到剪贴板 + 提示已复制"。

**这条路几乎没有维护成本**，建议优先做。

## 四、关于"用户手动登录 → 用他的 cookie 查"

技术上可行（内嵌 WebView 登录一次 → 取 cookie → 之后带 cookie 请求），代价：

- 各家前端改版就要跟着改；cookie 过期要重新登录；
- 账号被风控/封禁的风险由用户承担，需要在 UI 上写明；
- 存储 cookie 涉及安全（本地加密、不上传）。

**建议**：作为**最后手段**，且只对"确实没有免 key 接口"的服务做（如欧路网页版、金山网页版）。
有免费 key 的服务（DeepL/Baidu/金山/有道）优先用 key，稳定得多。

## 五、推荐实现顺序（每步都能独立验证）

1. **`translator`（Google，免 key）** —— 整句翻译，先跑通链路；
2. **有道 suggest JSON（免 key）** —— 英文查词；
3. **`ExternalAppProvider`（欧路 URL Scheme / GoldenDict）** —— 桥接本机应用，零维护；
4. **DeepL / 百度 / 金山（填 key）** —— 用户在设置里粘 key，质量优先时用；
5. **HTML 爬取（Bing / 汉典）** —— 免 key 兜底，正则维护；
6. **cookie 登录抓取** —— 仅当上面都不满足时再上。

## 六、接口抽象（保证"换引擎不改 UI"）

```dart
enum LookupAuth { none, apiKey, userToken, cookie, externalApp }

abstract class LookupProvider {
  String get id;            // 'google' / 'youdao' / 'eudic' ...
  LookupAuth get auth;
  Future<LookupResult> lookup(String text, {String? from, String? to});
}

class ChainProvider implements LookupProvider {
  // 依次尝试，全部失败 → LookupResult.empty（不抛异常）
}
```

配套：
- `LookupCache`：内存 + 磁盘，TTL 1h；
- 每次请求 3s 超时；
- 失败只返回"未查到"，**不弹错误对话框**；
- provider 在设置里可排序、可启停（用户自己决定用哪个）。

## 七、合规

- 用户在自己的设备上、用自己的账号查自己的内容，风险由其承担；
- 不内置任何第三方密钥、不绕过付费墙；
- 爬取接口在 UI 上标注"非官方，可能失效"。
