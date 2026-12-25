# 维护这个本地化分支

> 这份文档写给维护 `vvlang/Compositor-zh` 的人。**普通用户不需要看**——
> 他们只看 README（安装、功能、Gatekeeper 放行）。

README 里刻意不写这些：构建怎么跑、提交怎么组织、怎么同步上游。
对用户是噪音；对维护者是每天都要用三遍的东西。

## 目录

- [构建与发布](#构建与发布)
- [同步上游](#同步上游)
- [汉化机制](#汉化机制)
- [提交历史](#提交历史)
- [这个 fork 改过上游什么](#这个-fork-改过上游什么)

---

## 构建与发布

### 本机构建

```sh
bash scripts/package-adhoc-dmg.sh      # → dist/Compositor-<版本>.dmg
```

**用 `bash` 调用，不要用 `./scripts/package-adhoc-dmg.sh`。** 这个仓库在云同步
目录里，同步客户端会清掉可执行位（git 里是 755，工作区会被重置成 600）。
仓库里已经有两次提交在修这个问题（`86d3378`、`988dc47`）。

ad-hoc 签名、无公证，代价是首次打开要手动放行一次（README 里有三种解法）。

### 自动化

推到 `main` 会自动触发 `.github/workflows/release.yml`：

| 触发 | 结果 |
|---|---|
| 推 `main` | 按 `MARKETING_VERSION` 发布/更新 `v<版本>` Release，同名附件 `--clobber` 覆盖 |
| 打 `v*` tag | 发布一个按 tag 命名的 Release |
| 手动 | 同推 main，只是由人触发 |
| 每天 8:00 | `Upstream watch` 检查上游有没有新提交，有就在 run summary 里报告 |

**每个版本一个 Release**。早先让 `latest` 持有附件，结果 `--clobber` 只覆盖同名
文件而附件名带版本号，每升一次版本就留下一个旧的（1.4.8 / 1.4.10 / 1.5.1 同时挂着）。
现在按版本分开，workflow 里一条 DELETE 都没有。

`latest` 那个 Release 是旧结构留下的，不再更新，可以删：

```sh
gh release delete latest --repo vvlang/Compositor-zh --yes
```

### CI 的三个 job

| Job | 查什么 |
|---|---|
| `unit` | 全部单元 + 窗口测试 |
| `localization` | `audit-localization.sh`（含 `check-rawvalues.py`）+ `translate-missing.py --check` |
| `screenshots` | 上游加的，截图存进 artifact |

`verify.yml` 是上游文件，本 fork 相对它**只多出 `localization` 这一个 job**，
上游的东西一行没动——这样下次合并冲突最小。

`localization` 必须用 macOS：目录靠 `xcstringstool` 提取，换 Linux 目录一致性
那步会直接报错，形状检查还在，等于只验了一半。

### 本机跑测试

CI 用的是 Xcode 26.6 + macos-26。本机直连 `xcodebuild test` 会挂在两处，
都不是代码问题：

| 症状 | 原因 | 怎么办 |
|---|---|---|
| `No signing certificate "Mac Development" found` | 本机没有开发证书 | 加 `CODE_SIGN_IDENTITY=-` |
| `Library not loaded: @rpath/Sparkle.framework`，`different Team IDs` | app 带了 hardened runtime，Sparkle 是另一份签名 | 加 `ENABLE_HARDENED_RUNTIME=NO`，构建后再 `codesign --force --deep --sign -` 一次（与 `package-adhoc-dmg.sh` 同一手） |

照 CI 的样子跑：

```sh
xcodebuild build-for-testing -project Compositor.xcodeproj -scheme Compositor \
  -destination 'platform=macOS,arch=arm64' -configuration Debug \
  CODE_SIGN_IDENTITY=- ENABLE_HARDENED_RUNTIME=NO \
  GCC_OPTIMIZATION_LEVEL=s SWIFT_OPTIMIZATION_LEVEL=-O
codesign --force --deep --sign - <DerivedData>/Build/Products/Debug/Compositor.app
bash scripts/ci-tests.sh <DerivedData>
```

**DerivedData 不要放在这个仓库里**：它在云同步目录里，同步客户端会做两件事——
一是破坏 Sparkle.xcframework 里的符号链接（构建报 `could not determine executable path`），
二是**把产物里的可执行文件的执行位剥掉**（`chmod -x`）。后者更阴险：
构建照样成功，但测试宿主启动时 launchd 报 `Launchd job spawn failed`，
或者手动跑 app 直接 `Permission denied`——看起来像代码炸了，其实只是权限没了。
用仓库外的路径（`/tmp/CompDD` 或 `~/Library/Developer/Xcode/DerivedData`）就好。

`ci-tests.sh` 一次开四个测试进程，四个都在 main actor 上跑，彼此抢 GPU。
本机偶尔会出现 `The test runner hung before establishing connection`（宿主没起来，
不是用例失败）或某条像素级断言偶发——**以 CI 为准**。

### 关于 Sparkle

`Config/Info.plist` 的 `SUFeedURL` 指向**本仓库**：
`https://raw.githubusercontent.com/vvlang/Compositor-zh/main/appcast.xml`。
`SUPublicEDKey` 是我们自己生成的 EdDSA 公钥，私钥只在本机钥匙串
（服务名 `https://sparkle-project.org`）和 GitHub Secret `SPARKLE_PRIVATE_KEY` 里。

`scripts/publish-sparkle.sh` 在 CI 里负责签名并写回 `appcast.xml`；私钥经标准输入
送给 `sign_update`，不落盘。**没有这个 Secret 时那一步会跳过**：DMG 照发，但没有
appcast，Sparkle 不会提示更新。

**版本号两边必须一致。** appcast 的 `sparkle:version` 用的是 `CFBundleVersion`，
不是 `MARKETING_VERSION`。只改一边会出问题：appcast 说 49、DMG 里还是 48，
用户装完立刻又被提示同一版，死循环。所以 `CURRENT_PROJECT_VERSION` 和 appcast
要一起动。

上游的 `scripts/publish.sh` 仍然指向上游（`REPO=robbietilton/Compositor`）——
那是上游自己的文件，本 fork 不用它。

**推上游在结构上不可能**：`upstream` 的 push URL 是 `DISABLED://never-push-to-upstream`。

---

## 同步上游

### 流程

```sh
git fetch upstream
git checkout main && git pull --ff-only
git merge --no-ff upstream/main
```

上游的 `upstream` 标签会一起被 fetch 过来，**不要 `git push --tags`**——
那会把上游的 tag 推到你的仓库。

### 冲突怎么处理

冲突的根因不是逻辑打架，而是**同一行做了不同的事**：上游改了功能结构，
我们把同一行包进了 `L10n`。

```sh
git diff --name-only --diff-filter=U
git checkout --theirs <文件>     # 一律以上游为准
```

然后**把 L10n 包装重新贴回去**。保住功能比保住几处译文重要得多——代价只是
那几处界面显示英文。

L10n 那套「显示值与身份值分离」的改造（见下节）确实有效：1.5.1 那次合并
只有 2 个文件冲突，而 1.4.10 那次有 11 个。

### 合并后必跑

```sh
python3 scripts/gen-xcstrings.py       # 重新生成目录，报出待翻译条目
bash    scripts/audit-localization.sh   # 形状检查 + 目录一致性 + 枚举 rawValue 检查 + 枚举 rawValue 检查
python3 scripts/check-rawvalues.py          # 只查枚举的 rawValue 在不在目录里
python3 scripts/check-rawvalues.py          # 只查枚举的 rawValue 在不在目录里
python3 scripts/translate-missing.py --check   # 占位符完整性
xcodebuild -project Compositor.xcodeproj -scheme Compositor \
           -destination 'platform=macOS' test
```

**新文案不会让编译变红。** 漏翻的键只是静默显示英文，跑测试也发现不了——
只有审计脚本能抓到。

### 上游新测试常常假设英文

合并后跑测试时，如果上游新加的测试红了，多半是它硬编码了英文：

- 比对撤销名 → 改成 `L10n.string("...")`（本仓库既有写法，撤销名是读取时才查目录的）
- 比对 tab 标题 / 工程名 → 同上
- 写死像素阈值 → 改成按视图自身宽度判断，「未命名 2」比 "Untitled 2" 宽

**macOS 返回的 ICC 描述文件名是本地化的**：中文系统上 "Generic CMYK Profile"
查不到，返回的是「普通CMYK描述文件」。测试别断言英文名。

---

## 汉化机制

### 一条铁律

> **英文字符串永远不能进入「被比较」或「被持久化」的位置。**

只有显示路径才本地化。任何参与相等比较、当字典键、或者写进 `.comp` / manifest /
`UserDefaults` 的字符串，一律保持英文。

违反它**不会崩溃**，只会**静默失效**——这是最难查的一类 bug。

涉及的持久化标识符：混合模式 `blendMode`、调整类型 `adjustment.kind`、
曲线/色阶通道、`transform.sampling`、HSV 区间（同时也是 JSON 字典键）、
文本对齐。

### 三处「显示值与身份值分离」

这些是纯重构、不改行为，本地化并不依赖它们（上游可以拒绝）：

| 位置 | 改前 | 改后 |
|---|---|---|
| `UI/BlendModePicker.swift` | `NSMenuItem(title: rawValue)`，再用 `title` 反查枚举 | 身份移到 `representedObject`；标题用 `localizedName` |
| `UI/KeyboardShortcuts.swift` | `id = "\(group):\(title)"`，`group` 还参与逻辑比较 | `id` 和比较保持英文；新增 `displayTitle` / `displayGroup` |
| `Document/DocumentHistory.swift` | `beginEdit(_ name: String)` | 参数改成 `String.LocalizationValue`；撤销名读取时解析 |

### 工具

```sh
python3 scripts/gen-xcstrings.py            # 重新生成目录
python3 scripts/gen-xcstrings.py --check    # 只报告（CI 用）
bash    scripts/audit-localization.sh       # 形状检查 + 目录一致性
python3 scripts/translate-missing.py --check  # 占位符完整性，不需要密钥
python3 scripts/translate-missing.py        # 翻译缺失的（需要 MINIMAX_API_KEY）
```

**目录一致性只查「键在不在、译了没译」**，查不出占位符个数或顺序被改坏——
那类错误界面上不崩溃，只是显示错，所以 `translate-missing.py --check` 是独立的。


**枚举的 rawValue 是另一类盲区**：提取器看不见 `case sharpen = "Sharpen"` 里的
`"Sharpen"`，它不是界面文案，只靠 `scripts/curated.json` 手工补录。漏补的后果是
静默的——查表查不到不报错，界面上就是「Sharpen」而不是「锐化」。
`check-rawvalues.py` 专门盯这一类：它把每个声明了 `localizedName` 的枚举的 rawValue
逐个对一遍目录。
### 占位符

两种写法等价：文件里存 `%arg`（可移植），目录和运行时是 `%@`。
**写文件时用 `%arg`**——写成 `%@` 会造成键对不上，译文看起来存在却永远匹配不到。

校验规则来自对现有译文的实测，不是猜的：

- 占位符个数必须相等
- **顺序必须一致**（`String(format:)` 按位置取值，重排会静默装反）
- 译文非空、不等于原文、无残缺的 `%arg`

### 插值的类型决定键

目录里的键就是**运行时真正查找的那个字符串**，所以插值的类型不能随便：

| 插值 | 运行时键 | 目录里存的 |
|---|---|---|
| `\(String(x))` | `%@` | `%@` ✓ |
| `\(Int(x))` | `%lld` | `%@` ✗ |

`xcstringstool` 一律把插值提取成 `%arg`（脚本再换成 `%@`），但 `String(localized:)`
和 SwiftUI 的 `LocalizedStringKey` 在运行时是**按插值的类型**拼键的：Int 插值得到
`%lld`。目录里没有这个键，查表落空，界面静默显示英文——不报错、不崩溃，
审计脚本也发现不了（它只查「键在不在、译了没译」）。

所以**凡是插进键里的值，一律先包成 `String(...)`**：

```swift
L10n.string("\(String(Int(delay.rounded())))ms")     // 键 %@ms，目录里有
L10n.string("\(Int(delay.rounded()))ms")             // 键 %lldms，永远查不到
```

上游的 SwiftUI 字面量（`Text("\(Int(x)) px")`）踩的是同一个坑：它们不是 `L10n`
调用，目录里同样只有 `%@` 版本。要让它们翻译，得把插值也包成 `String(...)`。

### 「不需要翻译」的判据

不能靠「长得像不像缩写」判断。`RGB` 该保持原样，但 `Navigator`、`Format`、
`Filter` 长得也像缩写，却是货真价实的界面文案，按启发式会漏译。

只认两类明确的记号：全部是数字或标点（`100%`、`2 × 2`），或是已知单位/格式/
按键名（`px`、`JPEG`、`Esc`）。其余一律送去翻译——宁可多译几个词，不能漏译。

完整名单在 `scripts/gen-xcstrings.py` 的 `VERBATIM_OK`，
以及 `CompositorTests/LocalizationTests.swift` 的 `verbatimKeys`（两处都要改）。

---

## 提交历史

工作拆成了主题化的提交，上游可以只 cherry-pick 想要的，或者整组回退：

```
b187379  prepare for localization without changing behavior   ← 纯重构，对上游友好
b6250d3  route display sites through the catalog
ba82f1d  localize the interface in Simplified Chinese         ← 主体
dc2ddca  catch the strings the first pass missed
15786f8  translate documentation to Simplified Chinese
```

### 注释汉化

`EditorSession.swift` 和 `EditorCanvas.swift` 曾经有完整的中文注释，在 1.4.10 那次
同步时随上游重写回到了英文（现在这两个文件里的中文注释只剩零星几条）。

它们恰好是和上游冲突最狠的两个文件（`EditorCanvas.swift` 一次就改了 677 行），
而注释在运行时不产生任何作用——等于让每次同步的冲突面翻倍。

要恢复的话另开一轮，别在上游还在改这些文件的时候追着改。

回退到「中文界面 + 英文注释」的版本：revert 掉 `4d81eb5` 之上那个 `--no-ff`
合并提交。它是独立的一个 commit，回退不碰汉化本身。`l10n-comments` 分支还在。

### 每次同步的教训

- **2026-10-10（1.4.10）**：11 个冲突。上游为 16 位图层加了字段和参数，
  我们把同一行包进 L10n。代码取上游，汉化重新贴。
- **2026-10-13（1.5.1）**：只有 2 个冲突。L10n 的改造确实压小了耦合面。
- **2026-10-13（修 1.5.1）**：上游新测试暴露两个真 bug——带编号的工程标签
  一直显示英文（目录里只有 `Untitled`，没有 `Untitled %@`）；拖拽区断言写死
  10pt，中文标签更宽，12 个 tab 把它挤到 6pt。
- **2026-10-24（1.5.7）**：2 个冲突。代码只有 `GIFTimeline.swift` 一处——上游把
  「Original」换成了真实帧延时；appcast 两边各自更新源，取我们的。
  新的镜头特效带来 35 条新文案，顺带把上一轮漏登的 8 个枚举 rawValue 补上，
  目录从 1060 条涨到 1103 条。期间发现「插值的类型决定键」那类静默失配
  （Int 插值查 `%lld`，目录里只有 `%@`），本轮把 fork 自己那两处改掉了。
  另外上游这轮把 RGB Split 的模糊改成向两侧摊开，却没改它的测试——那条断言写死了
  单侧涂抹时的几何，照抄上游必然红。上游的 CI 恰好没跑到它（`verify.yml` 只在改了
  Filters/FilterSheet 之类时才跑 filter 组，而 1.5.7 只动了 `MetalDispersion.swift`）；
  我们这轮改了 FilterSheet，filter 组照跑，所以断言得自己改成新几何。
- **2026-10-25（1.5.8）**：2 个冲突。`CompositorApp.swift` 里两边各加了一个成员——
  我们拆出 `deleteLayerTitle`（每句单独进目录，中文语序才排得开），上游拆出
  `filterMenuItem`（滤镜菜单统一走它）。两个都留，但上游那个的标题要改取
  `localizedName`，不能照抄它的 `rawValue`。appcast 取我们的。
  这轮上游把工程格式版本提到 18（Vignette、Lens Effects、Tonal Contrast 成了调整
  图层），顺带修好了 1.5.4 与 1.5.5 存的工程打不开的问题。**格式版本跟着上游走，
  fork 不单独 +1**——单独加会让工程文件与上游互不兼容。中文的工程格式文档此前只
  写到版本 11（落后 6 个版本），这轮补齐到 18。
  Prism 改了行为：单双向可选、Offset 为 0 也生效、Blur 取代 Reach。带来 8 条新文案、
  5 条废弃文案（旧的 Reach 与两条 Threshold 说明）。
  这轮还撞上**上游自己的红 CI**：`AdjustmentEditorTests.sharedEditorsKeepPixelsDynamicAndSupportCancel`
  在 vignette / lensEffects / tonalContrast 三个用例上失败，上游在同一提交
  （7b5ba97，run 40118025373）也是同样三个用例红。逐字段比对后确认**不是产品缺陷**：
  面板里该有的值全都正确回填了（vignetteAmount 70、vignetteRoundness -40、
  tonalAmount 80、tonalRadius 30、lens .bokeh + .hexagon），唯一差异是 `radius`
  （5 对 10）——高斯模糊的半径，对这三种图层毫无意义。根因是断言的期望值只用
  `filterLayer.applied(to: FilterSettings())` 算，漏了 `beginAdjustmentEditing` 里补上的
  模糊/运动/噪点兜底值（`gaussianRadius` 的兜底是 10，而 `FilterSettings.radius` 的
  默认值是 5）。按 1.5.7 的惯例改断言（照实现同样的构造方式），**不改上游实现**。
- **2026-11-04（1.6.3）**：只有 appcast 一个冲突，代码零冲突。上游这轮加了
  拖拽时的尺寸标签、图层到画布边缘的距离（`LayerDistances`），并把 `showsBusy`
  从存储属性改成了计算属性——它每次读都要过一遍 `quickOperationsEnded`，好让
  UI 在长操作开始/结束时重算。
  上游新增的形状尺寸标签写的是 `Text("... (三元) ...(插值)")`：三元在 Swift 里
  只能是 String，`Text` 拿到的是普通字符串，**根本不会查表**——上游自己那句是英文。
  改成两个分支各用字面量（`"Line \(size.text)"` / `"Shape \(size.text)"`），
  键分别是 `Line %@` / `Shape %@`。这里要各写一个字面量：把三元放进
  `L10n.string` 里的话，两个分支的键会折叠成同一个 `%@ %@`，就分不出来了。
  顺带清掉一个失效键 `%@ %@`——它原先是从上游那行 `Text` 误提取出来的。

  **这一轮 CI 的 unit job 撞了 60 分钟超时，两次都是。** 排查结论是**runner
  偶发，不是代码缺陷**：

  | 证据 | 结果 |
  |---|---|
  | 本地跑全部测试 | 893 单元 + 27 窗口，全过 |
  | 本地用 CI 的方式跑（`scripts/ci-tests.sh`） | 71 秒跑完 477 个测试，全过 |
  | 本地跑上游 1.6.3 的原始代码 | 72 秒，同样正常 |
  | CI 日志 | 测试在 12:21 就 SUCCEEDED 了，是**脚本的后续分组**卡住 |
  | 上游同期 | 11-03 晚上连续 5 次跑有 3 次被 cancelled |

  顺带排除了两个想当然的假设：**不是查表慢**（实测 20000 次 `String(localized:)`
  只要 15.8 ms，即每次 0.6 微秒），**也不是我们的汉化层拖累了**（`first` 分组
  两边几乎一样：SelectionTests 41 秒对 35 秒）。

  **教训**：CI 变红先看日志里「测试输出结束」和「job 结束」的时间戳差。差值很大
  说明是脚本的某个分组卡住，不是测试慢。本地复现不了时，别急着改实现——
  先把「同一份代码在别处跑过吗」查清楚。

- **2026-11-05（1.6.4）**：只有 EffectsSheet 一个代码冲突（上游把 slider 的
  参数从 label 改名成 title，并去掉滑块的固定宽度）。跟着走宽度那半；标题继续用
  查过目录的值——上游那版是普通 String，`Text` 拿到不会查表。

  **1.6.3 那轮的「runner 偶发」结论要更正**：1.6.4 又慢了一轮（unit 跑了 35 分钟
  以上），而**上游在同一批提交上只用了 7 分钟**。所以不是 runner 的问题，是我们
  fork 特有的。又排除了几个：

  | 假设 | 实测 | 结论 |
  |---|---|---|
  | 是 `LocalizationTests` 拖慢的 | 去掉它后 `rest` 仍 75 秒（470 vs 477 个测试） | 不是 |
  | 是查表慢 | 每次 0.6 微秒，216 个调用点共 0.13 毫秒 | 不是 |
  | 是 `unit` job 的配置不同 | 与上游的 `verify.yml` **逐字相同**（只多一个 `localization` job） | 不是 |
  | 是本机快、CI 慢 | 本地用 CI 的方式跑 74 秒全过；上游代码本地 72 秒 | 本地复现不了 |

  剩下的差异只有我们 app 里的 String Catalog 和 L10n 包装。**最可能的机制**：上游
  这两轮把 `showsBusy` 从存储属性改成了计算属性（`_ = quickOperationsEnded;
  return busyShowing`），每次读都过一遍观察属性，好让 UI 在长操作开始/结束时重算。
  上游的 `Text("字面量")` 由 SwiftUI 缓存，我们的 `L10n.text(...)` 每次都真查表——
  重算次数一多，成本就被放大。

  **当时的决定：先不管。** `Release` workflow 独立构建 DMG，发布链路正常（1.6.4 已
  发布并实测可运行）。CI 慢只是反馈周期长。（后来证明：这个「我们 fork 特有」的
  判断是错的，见 2026-11-20 那条。）

  **上游在 1.6.12 从他们那边动了这个问题**（`a29f7ee`）：`ci-tests.sh` 加了
  `BATCH_LIMIT`（默认 20 分钟）看门狗——一个批次跑超时就停下、带着日志失败，
  并列出跑完了哪些测试，而不是把 job 拖到 workflow 的 60 分钟上限被无声砍掉。
  于是卡住的那批现在**会留下一份可读的日志**：跑完的测试都列在上面，卡住的那个
  就在没列出来的里面。下次再撞，先看 `<batch>.log` 尾部那行 `** ... stopped after
  20 minutes **`，再对照 xcresult 里没记录的套件，就能直接点名。

  **要动的话，方向是给 L10n 加缓存**，而不是改实现。但带插值的 `String.LocalizationValue`
  取不出自己的键（`key` 不是公开 API），缓存键不好构造，所以不是改几行的事——
  真要做，得先想清楚插值那部分怎么按「模板 + 参数」缓存。

  **教训**：说「是偶发」之前，先找上游在**同一批提交**上的耗时做对照。只看自己的
  历史数据不够——1.6.3 那轮就是靠「上游同期也有 3 次 cancelled」下的结论，
  而那些 cancelled 其实是被后续推送打断的（上游从未卡死过：成功的 run 是
  7–14 分钟，取消的那些都在 5–16 分钟之间结束，看打断时机），并不是 runner 慢。

- **2026-11-20（1.6.15）**：**CI 卡死的问题自己好了。** 根因不是我们 fork 特有的，
  上游从他们那边撞上了同样的症状，动手修的：

  | 时间 | Verify 用时 | 原因 |
  |---|---|---|
  | 11-17 | 60 分 51 秒 cancelled | 撞上 60 分钟上限 |
  | 11-18 | 8 分 23 秒 success | 上游 1.6.14 修了 Deselect-after-wand 的死等（`1f84c73`） |
  | 11-20 至今 | 5 分 20 秒 success | 上游 1.6.15 修了鼠标事件队列（`55fdb70` 等） |

  根因是**发鼠标事件并等待的测试会抢走彼此的事件**，抢错就永远等不到。我们比上游
  更容易撞上，是因为我们的 CI 把窗口测试和别的一起跑；上游 1.6.15 把行拖拽测试
  单独放一个批次（`40c5a8f`），并让它们发事件前先清空队列（`55fdb70`）。

  **这条结论值得记住**：那三轮我们以为是「我们 fork 特有的问题」，其实两边都有，
  只是我们被撞上的次数更多（我们跑同样的测试、窗口组排布不同）。**遇到 CI 怪异，
  先怀疑上游的测试，而不是自己的 fork。** 我们的 `BATCH_LIMIT` 看门狗帮不上忙——
  它只是让失败可见，不是修好。

- **2026-11-08（1.6.6）**：同步上游 1.6.5 与 1.6.6（共 13 个提交）。代码冲突仅 `RawDevelopSheet.swift`（上游把 Slider 换为自定义 AppSlider，本 fork 保持了 L10n 求值），`appcast.xml` 取本仓库。
  上游这轮重构了全应用滑块（引入 `AppSlider` 替代系统 Slider，支持吸附与 Liquid Glass 质感），改版了拾色器（更精简的面板与色相条设计，新增「当前颜色」与原色还原提示），并在打开图像作为文档时保持名称与导出路径、优化 ⌥⇧⌘S / ⌥⇧⌘W「导出为」快捷键。
  新增文案 2 条（「当前颜色」及拾色器原色恢复提示）。

- **2026-11-21（1.7.0）**：同步上游 1.7.0（共 3 个提交：`f7ae463`、`8391036`、`9e6fe04`）。代码零冲突，`appcast.xml` 取本仓库。
  上游这轮为调整与滤镜面板中的数字输入框（含色彩平衡等）增加了方向键（↑/↓，配合 Shift 为 10 倍）按末位数字步进的功能，并将版本号升至 1.7.0（build 75）。未引入新界面文案。

- **2026-11-28（1.7.6）**：同步上游 1.7.5 与 1.7.6（共 8 个提交）。冲突在 `GIFTimeline.swift`（上游重排了整块布局）与
  `ProjectTabs.swift`（上游改了标签样式），两处都是取上游再把 L10n 贴回去；`appcast.xml` 取本仓库。
  上游给 GIF 时间轴加了紧凑的播放控件，帧延时文案从 `%@ms` 改成 `%@ ms`（多一个空格）——旧键作废、新键另立。
  新增文案 5 条。

- **2026-11-29（1.8.1）**：同步上游 1.8.0 与 1.8.1（共 21 个提交），改动面 59 个文件、+2530/−361。
  这是本 fork 至今最大的一次上游同步，也是第一次撞上「上游自己造了一个 SwiftUI 组件」这种冲突形态。
  12 处冲突，其中 9 处是同一个形状：上游把所有分段选择器换成了新的 `CompositorSegmentedPicker`
  （`Compositor/UI/CompositorAppearance.swift`），它在内部用 `Picker(title, selection:)`，
  标题的类型是 `LocalizedStringKey`——**但这是上游自定义的类型，提取器认不出来**，
  于是「Mode / Type / Shape / Curve / Channel / Mixer / Component / Upright / Quality / Format / Sample」
  这些标题在目录里全部查不到，界面会静默显示英文。已把 `CompositorSegmentedPicker` 加进
  `scripts/gen-xcstrings.py` 的 `HELPER_CALLS`，由调用点扫描补录标题。
  另外这轮上游加了整套 MCP 控制（设置里的 ChatGPT / Claude / Claude Code 连接、随 app 分发的 `compositor-mcp` 小程序），
  新增文案 47 条；同时上游给「设置」窗口加了 AppKit 标题栏，`PanelTitleBar.install` / `panelTitle`
  这两个入口收的是 `String`，不查目录，得在调用点包 `L10n.string`。

  三个这轮才暴露的坑：

  1. **不要用 `git show :3:<file>` 整份取上游。** 冲突文件在索引里 stage 3 是上游的**整份文件**，
     照抄它会连带抹掉该文件里冲突区之外的 L10n 包装（上游的基线本来就是 `Text($0.rawValue)`，
     自动合并保住了我们的 `Text(verbatim: $0.localizedName)`）。正确做法是在工作区的自动合并结果上，
     逐个冲突块取上游那一侧。
  2. **同一个英文键在两处意思不同**：「Type」在文字工具的标题上是「文字」，
     在污点修复（Spot Healing）的模式选择器上却是「类型」。目录按英文键索引，
     两者只能共用一条译文。这个分段控件的标题不显示、只给 VoiceOver 读，
     所以给污点修复那处另起了个键「Healing type」——源码与上游有一处一词之差，换来读起来正确。
  3. **审计规则要跟着上游的重构改**：`ExportFormat` 这类「不翻」的例外原本靠行内出现类型名来排除，
     上游把类型名挪到上一行之后排除就失效了。现在改成认 `Text(verbatim:)` 这个显式 opt-out——
     作者明写「这句不翻」比按类型名排除更不容易失效。

  这轮还挖出几类**与上游无关、一直存在**的漏洞，症状都是「中文界面里冒出英文」：

  - **枚举的 rawValue 从没补录**：`case sharpen = "Sharpen"` 里的 "Sharpen" 提取器看不见，
    只靠 `curated.json` 补录。漏补的一共有 12 个——Sharpen、Reduce Noise、Rim Light、
    Volumetric Light、Alpha，以及 Camera Raw 面板的六个小节标题（颜色分级、颜色混合器、
    效果、光学、几何、校准）。这些标题一直在中文界面里显示英文。新增了
    `scripts/check-rawvalues.py` 把这一类盯死，已挂进 `audit-localization.sh`。
  - **扫描器自己有三个洞**：
    (a) `String(localized:` 的匹配停在冒号上，开括号取错了位置，配对会一路扫到文件后面去，
        把无关代码里的字面量当成键；
    (b) `eye(...)` 的文案在 `name:` 标签位上（第一个参数是 `shown:`），按「第一个位置参数」
        扫不到，于是「在预览中隐藏%@」这类键从来没进过目录；
    (c) **模板键与运行时整句键要分清**：`L10n.string("A \(x) B")` 查的是模板 `A %@ B`，
        而 `L10n.string(String.LocalizationValue("A \(x) B"))` 查的是拼好的整句 `A <x> B`——
        后者按模板建键永远查不到。扫描器现在会认这两种。
  - **`.help` 和 `.accessibilityLabel` 对 String 变量的处理不一样**：`.help` 有 `String` 重载，
    拿到的是原文；`.accessibilityLabel` 没有 `String` 重载，String 会被转成
    `LocalizedStringKey` 去查表。所以 `.accessibilityLabel(英文键)` 是查得到目录的，
    不必再包一层——包了也不坏，但没必要。
  - **取色器窗口的标题保持英文**：`ColorPickerState.target.title` 拼的是
    「Color Picker (Text Color)」这一串，其中「Light N」的 N 是运行时下标，
    键数无上限，没法在目录里建键。而色块的标题（Extension Color 等）是这个串的一部分，
    单独翻它只会得到「Color Picker (扩展颜色)」这种中英混排。这条链整体不动。

- **2026-12-03（1.8.2）**：同步上游 1.8.2（共 4 个提交：`b869f87`、`48bc310`、`1a0e060`、`f581f6f`）。代码零冲突，`appcast.xml` 取本仓库。
  上游这轮改进了 MCP 调整图层的参数暴露、嵌套局部更新与非法字段报错，并优化了 PSD 导出时的内存占用（逐图层写出，仅保留约一份像素拷贝），将版本号升至 `1.8.2`（build 84）。未引入新界面文案，工程格式版本仍为 23。

- **2026-12-07（1.9.2）**：同步上游 1.8.3 / 1.9 / 1.9.1 / 1.9.2（共 24 个提交，`f581f6f..ceca442`）。9 个冲突文件（`appcast.xml` 取本仓库，其余 8 个 Swift 文件取上游逻辑并补回 `L10n` 包装）。
  上游这轮带来了 WebP 导出（内嵌 libwebp 1.6.0 编码器）、16 位 PSD 导入、画笔「钢笔 / 铅笔」模式（`BrushKind`）、图层「填充（Fill）」效果与 PSD 图层效果导入（工程格式升至 **v24**）、涂抹/液化松手提速、图层效果单步撤销与带效果图层实时预览优化。
  本地化适配要点：为 `BrushKind` 补 `localizedName` 并把 `BrushControls.swift` 的 `Label(kind.rawValue, ...)` 改为 `kind.localizedName`；将 `ExportAsSheet.swift` 新增的 WebP 无损三元表达式改为走 `L10n.string`；`ProjectController.savePromptName` 改取 `tab.title` 以保证中文关闭提示名一致；同时修掉 `ProjectWorkspace.receive` 打开图片作为文档时未清空 `tab.localizedDefaultName`（导致标签名一直显示「未命名」）的遗留 bug；同步更新 `SavePromptNameTests` 与 `FillEffectTests` 中的英文断言。新增译文 7 条（含 3 个 `BrushKind` 枚举值），废弃旧导出提示 1 条；同步更新 `docs/project-format.zh-CN.md` 至版本 1–24。

- **2026-12-10（1.9.3）**：同步上游 1.9.3（共 8 个提交，`ceca442..4ffa040`，build 89）。6 个冲突文件（`appcast.xml` 取本仓库；`HueSaturation.swift` 取上游；4 个 `CameraRaw*Controls.swift` 保留本地化 `.help(hint)` 并接入上游新增的 `.arrowSteps(...)`）。
  上游这轮为所有调色/设置面板数字框补齐 ↑/↓（Shift 10 倍）步进，为滤镜面板与「色相/饱和度」面板加入独立的面板内撤销/重做（⌘Z / ⇧⌘Z），为体积光/RGB 分离/渐进模糊选点加上十字准星，并修复 Shift 直线画笔松手尾线问题。未引入新界面文案，工程格式版本仍为 24。

- **2026-12-18（1.9.5）**：同步上游 1.9.4 与 1.9.5（共 18 个提交，`4ffa040..79ef208`，build 91）。仅 2 个冲突文件（`appcast.xml` 取本仓库；`ContentView.swift` 在 `toolHint` 中补入透视裁剪提示并保留 `Text(verbatim: toolHint)`）。
  上游这轮新增网格变形（Mesh Warp，带固定控制点、贝塞尔手柄与平滑衰减）、透视裁剪（Perspective Crop）、像素化滤镜（Pixelate）、内容识别填充排除区域与自适应扩图，以及 MCP `import_media` 无人值守 RAW 导入（同步更新了 `docs/mcp.zh-CN.md`）。顺带将 `CropControls.swift` 比例菜单中的 Free / Canvas / Perspective 走 `L10n.name` 显示（底层 `.tag` 保持英文）。新增译文 13 条（含 `FilterKind.pixelate` 及 `Perspective Crop` / `Warp Layer` 撤销名），工程格式版本仍为 24。

- **2026-12-21（2.0）**：同步上游 2.0（共 6 个提交，`79ef208..cabf6f4`，build 92）。4 个冲突文件（`appcast.xml` 取本仓库；`CompositorApp.swift`、`LayersPanel.swift` 取上游可见滤镜过滤逻辑并保留 `localizedName`；`CommandPaletteTests.swift` 补传 `for: session, filters: .shared` 并保留本地化查找）。
  上游这轮新增「复古印刷（Retro Print）」滤镜（半调网点、油墨磨损、颗粒与辉光）、为「辉光（Bloom / Glow）」增加亮度阈值并随调整图层保存（**工程格式升至 v25**），并在「设置」新增「滤镜」页允许隐藏菜单中的滤镜（同时保留在 `⌘F` 搜索命令中）。
  本地化适配要点：`CompositorSettingsView.swift` 的 `FilterSettingsPage` 拆开快捷键说明的两条分支、`column(...)` 标题和 `FilterVisibilityRow` 改用 `L10n.string` / `kind.localizedName`；`CommandPalette.swift` 隐藏滤镜条目改按本地化菜单路径拼接（避免中英混排和刷新重复），同步适配 `FilterMenuTests.swift`；由于上游将设置页标题改为自定义 `SettingsPageTitle`，将 `General` / `Updates` / `Filters` 与 `Retro Print` 一并补入 `curated.json`。新增译文 18 条，同步更新 `docs/project-format.zh-CN.md` 至版本 1–25。

- **2026-12-25（2.2）**：同步上游 2.1 / 2.1.1 / 2.2（共 19 个提交，`cabf6f4..17e0b7f`，build 95）。4 个冲突文件（`appcast.xml` 取本仓库；`ContentView.swift` 采纳上游拆出的 `EditorStatusBar` / `EditorTimelines` / `NavigatorCorner` / `EffectsEditingWatcher` 并将本地化 `toolHint` 迁入 `EditorStatusBar`；`ExportAsSheet.swift` 在 `L10n.text` 分支中补入 `.mov` 说明；`TransformInspector.swift` 同时保留上游 `layerID` 与本分支 `label: String.LocalizationValue` + `id`）。
  上游这轮大幅优化了编辑/保存/打开/复制性能与大文档历史步数、16 位图层 Camera Raw 单遍直通、无卡顿 RAW 导入、跨工程复制图层保持相对画布中心位置、拖拽图片居中放置、打开工程首帧居中、影片图层在复制/裁剪/画布尺寸/图像尺寸下保留影片属性、模糊调整图层保持实心画布边缘，并在「导出为…」中新增带音频的 **MOV 影片导出**。
  本地化适配要点：为新增枚举 `MovieQuality` 在 `L10n.swift` 补 `localizedName` 并更新 `ExportAsSheet.swift` 的品质菜单；将 `"About " + ByteCountFormatter...` 拼接改为 `L10n.text("About \(sizeText)")`；为 `MovieExportError` 补 `L10n.string`；将 `High` / `Medium` / `Low` 统一译为「高 / 中 / 低」（兼容色相范围与影片画质两处），`Medium` 补入 `curated.json`。新增译文 7 条（目录总计 1325/1325），工程格式版本仍为 25；同步更新 `README.zh-CN.md`。

---

## 这个 fork 改过上游什么

除汉化外还有几处，都是 fork 需要的：

| 改动 | 为什么 |
|---|---|
| `CFBundleDisplayName` = 「Compositor 中文版」 | 在「应用程序」里区分于上游英文版 |
| About 面板 + 译者署名 | 上游没有这个面板，SwiftUI 也不会自动补 |
| `README.zh-CN.md` 及配套文档 | 中文版文档 |

**待办**：`docs/project-format.zh-CN.md` 已跟到版本 1–25（代码 `ProjectManifest.current` 也是 25）。
`docs/writing-comp-files.zh-CN.md` 还落后于英文版（PDF 转 PNG、新的调整类型那两段
已同步过，但整体仍需通读一遍）。
| `.github/workflows/release.yml` | 自动构建 ad-hoc DMG（上游那份需要 Developer ID 证书） |
| `.github/workflows/verify.yml` 的 `localization` job | 本地化不报错，得单独守 |
| `.github/workflows/upstream-watch.yml` | 每天检查上游更新 |
| `.gitignore` 补 `*.profraw` | 测试跑出来的覆盖率产物 |

冲突处理时**上游的文件优先保持上游原样**：`README.md` 只改 fork 必须说明的
地方（语言切换、下载来源、Translations 章节），功能列表等一律不动。
