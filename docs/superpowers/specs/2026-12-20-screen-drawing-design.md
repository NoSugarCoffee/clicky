# 边讲边画：Clicky 屏幕画图设计

## 意图

Clicky 回答屏幕相关的问题时，如果只能在讲完后让蓝色光标飞到一个点，用户听到"点右上角那个按钮，再把它拖到下面的轨道"这类讲解，仍要自己把话和屏幕对上。

本设计让 Clicky 在说话的同时把讲到的东西画在屏幕上：圈出控件、框出区域、画箭头和多边形、贴文字标签。讲到哪一句，那一句对应的图形才出现。

## 目标

- 一次回答由若干"讲解段"组成，每段是一句要说的话加零到多个图形；某段的语音开始播放时，该段的图形开始描出。
- 支持七种图形：光标指向、圆环、矩形高亮、箭头、折线、多边形、文字标签。
- 第一句话在模型生成完整段回复之前就能出声。
- 图形在回答说完后自动消失，用户再次按下热键时立即消失。
- 与屏幕无关的问题不画任何东西，只说话。

## 非目标

- 分步教学（检测用户点击后进入下一步）。
- 图形跟随页面滚动。
- 用户自己在屏幕上圈画作为提问上下文。
- 卡片、照片、3D 模型、手绘抖动风格、历史回放。
- 改动新手引导演示（`onboardingDemoSystemPrompt` 及其 `[POINT]` 解析保持原样）。
- 换用实时语音模型。

## 反目标

出现以下任一情况，即使功能可用也算失败：

- 浮层拦截了鼠标或键盘事件。浮层窗口必须保持 `ignoresMouseEvents = true`。
- 图形在回答结束后残留在屏幕上。
- 图形明显画错位置却不提示。画错比不画更糟，提示词要求模型只在确有帮助且能看清目标时才画。
- 移动用户的真实鼠标指针。

## 约束

- 模型看到的截图最长边为 1280 像素（`CompanionScreenCaptureUtility`），坐标精度以此为上限。
- 聊天请求经 Worker 的 `/chat` 以 Anthropic Messages 格式流式返回文本。Worker 有两条上游路径：直连 Anthropic，或走 OpenRouter 的 `/messages`。设计只依赖流式文本和流末尾的 `stop_reason`，两条路径都适用。
- 语音合成经 Worker 的 `/tts`，请求体为 `{ "text": ... }`，返回一段 MP3。Worker 的两条上游路径是直连 ElevenLabs 和 OpenRouter 的通用语音接口；后者拿不到字符级时间戳，因此设计不能依赖 ElevenLabs 专有能力。
- 每块屏幕有一个全屏透明的 `OverlayWindow`，内容是 SwiftUI 的 `BlueCursorView`，坐标原点在左上角。
- 不能在终端运行 `xcodebuild`（会使系统权限失效）。纯逻辑因此放在只依赖 Foundation 和 CoreGraphics 的文件里，既属于 Xcode 的应用目标，也能由根目录的 `Package.swift` 单独构建并用 `swift test` 测试。

## 用户看到的行为

用户按住热键问"怎么在 Xcode 里提交代码"，松开后：

```
时间 ─────────────────────────────────────────────────────────►
语音  "看到顶部的 source control 菜单了吗"   "点开它，选 commit"
屏幕   ◯ 圆环描出，圈住菜单                   → 箭头从菜单指向 commit 项
       ▭ 标签 "source control"                （上一句的圆环和标签仍在）
                                                             说完 1 秒后全部淡出
```

- 图形用描边动画画出，每个 0.4 秒；同一段有多个图形时依次开始，间隔 0.15 秒。
- 一次回答里先出现的图形保留到回答结束，方便前后对照，不逐个定时消失。
- 屏幕上的回复文字随各段开始播放逐段追加。
- 最后一段语音播完 1 秒后，所有图形在 0.4 秒内淡出。
- 用户中途再次按下热键：语音立刻停止，图形立刻清空。
- 目标在另一块显示器上时，图形画在那块显示器上。

## 方案比较

| 方案 | 做法 | 取舍 |
|---|---|---|
| A. 分段输出 + 按段合成语音（采用） | 模型逐行输出讲解段，每行一个 JSON 对象；每段单独合成语音并依次播放，某段开始播放时画它的图形 | 同步只依赖"这段音频开始播放"这一事件，不需要时间戳；第一段到达就能出声；不依赖特定模型或语音服务。代价是句间可能有轻微停顿，语音请求次数变多 |
| B. 工具调用返回整份讲解 + 整段语音 + 字符时间戳对齐 | 模型用一次工具调用返回全部讲解段；整段文本一次合成，用 ElevenLabs 的字符时间戳决定每个图形的出现时刻 | 语音最连贯、同步最精确。但必须等整份输出完成才能出声；时间戳只有直连 ElevenLabs 才有，Worker 的 OpenRouter 语音路径用不了 |
| C. 在回复文本末尾加标签，讲完后一次画出 | 在 `[POINT]` 旁增加 `[DRAW:...]` 标签，语音开始时把所有图形一起画出 | 改动最小。但图形和话语对不上，失去"讲到哪画到哪"；多边形的点列用正则解析脆弱，解析失败时标签会被当成台词念出来 |

采用 A。它是唯一同时满足"边讲边画"和"Worker 的两条上游路径都可用"的方案，并且不必等整段回复生成完才出声。

## 设计

### 1. 输出协议

模型的回复是 JSON Lines：每行一个讲解段，不含其他文字。

```json
{"say":"see that source control menu up top?","shapes":[{"type":"ring","center":[285,11],"radius":18},{"type":"label","at":[285,44],"text":"source control"}]}
{"say":"click it and hit commit.","shapes":[]}
```

- `say`：这一段要说的话，非空，遵守提示词里的口语风格规则。
- `shapes`：这一段要画的图形。可以为空数组，也可以省略，省略等同于空数组。

图形按 `type` 区分：

| type | 字段 | 画出来是什么 |
|---|---|---|
| `point` | `at: [x, y]`，`label: 文本` | 蓝色光标飞到该点，停留约 3 秒后飞回。`label` 只进日志和统计，不显示 |
| `ring` | `center: [x, y]`，`radius: 正数` | 圆环 |
| `highlight` | `rect: [x, y, 宽, 高]`，宽高为正数 | 圆角矩形框，内部半透明填充 |
| `arrow` | `from: [x, y]`，`to: [x, y]` | 带箭头的线段 |
| `line` | `points: [[x, y], ...]`，至少 2 个点 | 折线 |
| `polygon` | `points: [[x, y], ...]`，至少 3 个点 | 闭合多边形 |
| `label` | `at: [x, y]`，`text: 非空文本` | 文字胶囊，`at` 是胶囊中心 |

所有图形可带 `screen: N`（从 1 开始，对应截图标签里的屏幕编号），省略时取光标所在屏幕。坐标是该屏幕截图的像素坐标，原点在左上角。

`point` 取代了普通回答末尾的 `[POINT]` 标签；新手引导演示仍用它自己的提示词和 `[POINT]` 解析。`point` 不进入下文的可见图形列表：它沿用光标自己的飞行、停留、飞回时序，飞回后自行结束，不随图形一起清空。

类型定义在 `ExplanationSegment.swift`：`ExplanationSegment { say, shapes }`，`DrawingShape` 是按 `type` 区分的枚举，两者都是 `Decodable`。校验在解码时完成：`say` 非空、图形字段齐全、点是恰好两个数、点数下限、半径和宽高为正、标签文字非空、`type` 是已知的七种之一，任何一项不满足即解码失败。解码一行的入口还接收本次请求发出的截图张数，`screen` 超出 `1...张数` 同样算解码失败，这样后面的代码拿到的图形一定能找到它的屏幕。解码失败抛出 `ExplanationLineDecodingError`，带从 1 开始的行号、原始行文本和原因。

### 2. 流式解析

`ClaudeAPI.analyzeImageStreaming` 在每个文本增量到达时用累计文本回调调用方。回调可以抛错，抛错即放弃这条流并把错误交还调用方，所以某一行解码失败时不会继续读流。

- `ExplanationLineSplitter.newlyCompletedLines` 接收累计文本和一个游标（已消费的字节数和行数），返回新完成的行和新游标。每出现一个换行符，这一行就被解码成一个 `ExplanationSegment` 并立刻交给播放队列。
- 流结束时，`ExplanationLineSplitter.unterminatedFinalLine` 取出最后一个换行符之后的文本（它可能没有换行符）并解码。
- 空行跳过，但仍计入行号。
- 行切分和单行解码都是纯函数。

流式请求的 `max_tokens` 是 2048，为图形坐标留出空间。`ClaudeAPI` 把流里 `message_delta` 事件的 `stop_reason` 一并返回（SSE 行的解析是 `ClaudeStreamEvent.swift` 里的纯函数）。回答因 `max_tokens` 被截断时，末尾没有换行符的那一行通常是半截 JSON：这种情况下丢弃该行、记日志并上报 `ClickyAnalytics.trackResponseError`，回答按正常结束处理。

### 3. 分段语音播放

`ElevenLabsTTSClient` 按序播放一个讲解段队列：

- 讲解段一到达就入队并发起它的语音请求。请求并行，同时最多 2 个：一次合成远快于一句话的播放时长，2 个足以让下一段音频提前就绪，又不会把一次长回答的请求同时压给语音服务而触发它的并发限制。
- 播放严格按入队顺序。某段音频开始播放时，执行入队时随该段传入的回调；播完后（`AVAudioPlayerDelegate` 的播放结束回调）开始下一段。下一段音频还没回来就等待。
- 调用方在流结束时声明"不会再有新段"，然后等待队列播完。等待在全部播完时返回，在某段语音失败时抛出 `SpeechQueueFailure`，在播放被停止或等待的任务被取消时抛出 `CancellationError`。
- `isPlaying` 在队列里还有未播完的段时为真（包括还在等音频的段），`scheduleTransientHideIfNeeded` 依赖这一语义。
- `stopPlayback()` 停止当前音频、清空队列、取消未完成的请求。
- 某段语音请求失败或音频无法播放时，队列立即停止并丢弃其余各段，此后入队的段不再播放。

"先请求谁、下一个播谁、队列何时算播完、失败时已经播了几段"由 `OrderedSpeechQueue.swift` 里的值类型状态机决定，它不依赖音频和网络，`ElevenLabsTTSClient` 只负责把事件喂给它并执行它返回的动作。

回复任务一直存活到队列播完。`voiceState` 在第一段开始播放时从 `.processing` 变为 `.responding`，最后一段播完后变为 `.idle`。用户按热键打断时，在取消回复任务的同一处把 `voiceState` 置回 `.idle`：听写状态订阅里有 `guard self.voiceState != .responding`，状态停在 `.responding` 会让录音波形不出现。

### 4. 坐标换算

`ScreenshotDisplayGeometry`（截图像素尺寸加屏幕的 `displayFrame`）上的纯函数把截图像素坐标换成该屏幕浮层内的 SwiftUI 坐标：

```
overlayX = screenshotX × (displayWidthInPoints  / screenshotWidthInPixels)
overlayY = screenshotY × (displayHeightInPoints / screenshotHeightInPixels)
```

浮层与屏幕同大且原点同在左上角，不需要翻转 Y 轴。超出截图范围的坐标先夹到截图边缘再换算，而不是丢弃该图形；矩形按两个对角分别夹住。半径这类长度按水平方向的比例缩放：截图保持屏幕的宽高比，而截图高度在截取时被取整，水平比例才是精确的那个。

`point` 通过 `detectedElementScreenLocation` 驱动光标飞行，需要 AppKit 全局坐标（截图像素 → 显示点 → 翻转 Y → 加屏幕原点）。这是同一个类型上的另一个纯函数，普通回答的 `point` 和新手引导演示共用它。

`ScreenshotDisplayGeometry.placed(_:)` 把一个 `DrawingShape` 换成它的去处：`point` 变成光标目标（全局坐标加 `label`），其余变成 `OverlayDrawingShape`（坐标已是浮层点）。

### 5. 浮层渲染

`CompanionManager` 发布 `visibleDrawingShapes`，每项是一个 `VisibleDrawingShape`：唯一标识、`OverlayDrawingShape`、所属屏幕的 `displayFrame`、它在本段图形里的次序。

每个 `OverlayWindow` 的 `BlueCursorView` 带一个背景层 `ScreenDrawingOverlayView`，只收到 `displayFrame` 等于本屏幕的图形。用背景层是因为它与 `BlueCursorView` 的范围完全重合，图形坐标与光标坐标必然对齐，并且始终在光标下方。`ScreenDrawingOverlayView` 以值的形式接收图形，不依赖 `CompanionManager`。

- 圆环、矩形、箭头、折线、多边形各是一条 `Path`（SwiftUI 的 `Shape`），用 `trim(from: 0, to: 进度)` 做描边动画：0.4 秒，`easeInOut`，按段内次序每个延后 0.15 秒。圆环从正上方起笔；箭头先画杆再画头。
- 线宽 3 点，圆头圆角，颜色用 `DS.Colors.overlayCursorBlue`，外加一圈深色柔和阴影（黑色 45% 不透明度，半径 3，向下偏移 1），保证在亮色和蓝色背景上都看得清。
- 矩形高亮内部填充 14% 不透明度的同色。
- 标签是蓝底白字的胶囊，13 号半粗字体，以缩放加淡入出现；它的中心被夹在屏幕范围内，贴边的标签不会被截掉。
- 图形从列表里移除时在 0.4 秒内淡出。
- 图层设了 `allowsHitTesting(false)`，窗口本身保持 `ignoresMouseEvents = true`，不响应任何输入事件。

### 6. 生命周期与打断

- 某段开始播放 → 把该段的图形追加到可见图形列表，把它的 `say` 追加到屏幕上的回复文字。
- 最后一段播完 → 等 1 秒 → 清空列表。
- 用户再次按下热键、新的提问开始、或发生错误 → 立即清空。清空是 `CompanionManager` 上一个独立的方法 `clearVisibleDrawingShapes()`，在热键按下处（`currentResponseTask?.cancel()` 旁）和回复任务的结束处调用。它不放进 `clearDetectedElementLocation()`，因为光标飞回原位时也会调用那个方法，会把仍在讲解中的图形擦掉。
- `point` 的光标飞行不受上述清空影响，按热键也不会中断它。
- 连续两段都有 `point` 时，后一个目标直接接管：光标从当前位置飞向新目标。每次指向有自己的序号，前一次指向留下的"停留 3 秒后飞回"定时回调只对自己的序号生效，不会把后一次指向提前结束。
- "隐藏 Clicky"模式下，浮层的自动淡出要等图形清空之后再开始。

已知局限：截图在提问瞬间拍下，图形出现时屏幕可能已经变化（用户滚动或切换了窗口），此时图形会错位，直到回答结束或再次按热键才消失。

### 7. 提示词与对话历史

普通回答的系统提示词 `companionVoiceResponseSystemPrompt` 放在 `ExplanationProtocolPrompt.swift`，与解码器相邻且不依赖应用的其他部分：测试用真实解码器解码提示词里的每个示例，提示词与解码器不会各走各的；测试工具也能直接拿上线的提示词去调模型。

提示词保留全部口语风格规则，并说明输出协议：整个回复只能是 JSON Lines（不要 markdown、不要代码围栏、不要多余文字），每个 `say` 一到两句短话，七种图形各自的写法，坐标系，屏幕编号，何时该画（用户在问怎么做、找某个东西、要求解释或标出屏幕上的内容）与何时不画（常识问题、与屏幕无关、看不清目标）。配四个示例，其中一个是不画图的回答，一个画在第二块屏幕上。

对话历史里的助手回复存成只含 `say` 的 JSON Lines（去掉 `shapes`）。这样历史中的格式与要求的输出格式一致，模型不会被旧回复带回纯文本；旧截图不在历史里，保留旧坐标没有意义。模型照着历史省略 `shapes` 时，按协议仍是合法输出，提示词也说明了历史里不带图形只是存储方式。

历史在一次回答结束时写入，无论它是正常说完、被打断还是中途出错；内容是已经开始播放的那些段。一段都没播放时不写入。新的提问在读取历史之前先等被它打断的那次回答写完历史，历史的顺序和内容因此是确定的。

### 8. 错误处理

按"出错时用户已经听到多少"分两种情况：

- 一段都还没播放（请求失败、第一行就无法解码、第一段语音合成失败）：整体失败。屏幕文字显示 "Clicky couldn’t get a reply. Try again."，并触发 `speakCreditsErrorFallback()`。
- 已经播放了至少一段：停止播放队列、清空图形、丢弃后续内容，屏幕文字显示 "Clicky couldn’t finish. Try again."。不触发 `speakCreditsErrorFallback()`，那句"额度用完了"的系统语音在这里是错误信息。

两种情况都记日志并上报统计：语音合成失败上报 `ClickyAnalytics.trackTTSError`，其余上报 `trackResponseError`。

哪些情况算出错：

- 某一行无法解码成讲解段。唯一的例外是第 2 节所述因 `max_tokens` 截断的末行。不做"把无法解码的行当普通台词念出来"的兜底，那会把 JSON 念给用户听。
- 某段语音合成失败，或它的音频无法播放。
- 图形的屏幕编号超出范围，按解码失败处理。

读取回复和播放队列是同一个任务组里的两个任务，任何一个失败都会立刻取消另一个：语音失败时不再继续读流，某一行解码失败时前面各段的声音和图形也随即停止。

模型回复为空时，屏幕文字显示 "Clicky received an empty reply. Try again."。

## 涉及文件

| 文件 | 内容 |
|---|---|
| `ExplanationSegment.swift` | 讲解段与图形的类型和解码校验、行切分、历史格式、坐标换算，全部是纯函数 |
| `ExplanationProtocolPrompt.swift` | 普通回答的系统提示词 |
| `OrderedSpeechQueue.swift` | 按序播放队列的值类型状态机 |
| `ClaudeStreamEvent.swift` | SSE 单行解析，含 `stop_reason` |
| `ScreenDrawingOverlayView.swift` | 图形图层 |
| `CompanionManager.swift` | 回复管线（流式分段、入队、图形、生命周期、历史、错误处理）、可见图形状态 |
| `ElevenLabsTTSClient.swift` | 驱动 `OrderedSpeechQueue`：语音请求、`AVAudioPlayer` 播放、段开始回调、等待队列结束 |
| `ClaudeAPI.swift` | 流式调用的 `max_tokens`、返回 `stop_reason`、可抛错的文本回调 |
| `CompanionScreenCaptureUtility.swift` | 每张截图提供它的 `ScreenshotDisplayGeometry` |
| `OverlayWindow.swift` | 给 `BlueCursorView` 加图形背景层；指向序号 |
| `leanring-buddyTests/` | 单元测试 |
| `Package.swift`、`scripts/typecheck-app.sh` | 不经 Xcode 的测试和整个应用目标的类型检查 |
| `AGENTS.md` | 架构说明、Key Files 表、不经 Xcode 的检查方法 |

Worker 不需要改动。

## 验证

单元测试用 Swift Testing 编写，`swift test` 和 Xcode 的测试目标运行的是同一批测试文件。`scripts/typecheck-app.sh` 用应用目标的编译设置对全部源文件做类型检查。测试覆盖纯逻辑：

- 每种图形的合法 JSON 能解码；缺字段、未知 `type`、点数不足、`say` 为空、半径或宽高非正、屏幕编号越界、不是 JSON 时解码失败，错误带行号和原文。
- 行切分：一个增量里含多行、一行跨多个增量、末行无换行符、空行、多字节字符。
- 坐标换算：1280×831 截图对应 1512×982 显示区域时的角点和中心点；越界坐标被夹住；矩形和半径的缩放；到 AppKit 全局坐标的换算。
- 播放队列：音频乱序到达仍按序播放、下一段等它的音频、并发上限、停止后清空且忽略迟到的事件、失败时报告此前已开始播放的段数、最后一段播完之前一直算未完成。
- SSE 行解析：文本增量、`max_tokens` 与其他 `stop_reason`、结束标记、无关的行。
- 提示词里的每个示例行和每种图形的写法都能被真实解码器解码。
- 历史格式只含 `say`，并能被解码器读回。

手动验收：

1. 在 Xcode 里问"怎么提交代码"：说到菜单时圆环圈住 Source Control 菜单，说完后 1 秒图形消失。
2. 问"HTML 是什么"：没有任何图形，语音正常。
3. 回答进行到一半再次按热键：语音和图形同时立刻消失。
4. 双显示器，目标在非光标所在屏幕：图形出现在正确的屏幕上。
5. 打开一张几何示意图，让它"在屏幕上画出来解释"：多边形和标签随讲解依次出现。
6. 图形显示期间点击其下方的按钮，点击能穿透。

精度基线：选 10 个目标明确的界面提问（菜单、按钮、输入框），记录圆环中心是否落在目标控件范围内。这是验收测量，结果不影响本设计的交付。10 个里少于 8 个命中时，在开始"后续阶段"里的任何一项之前，先单独设计精度改进。候选手段有两个：辅助功能 API 的控件边框吸附；仓库里尚未启用的 `ElementLocationDetector` 的思路（Computer Use 工具定义加推荐分辨率）。后者现在的实现用应用内密钥直连 Anthropic，不符合"密钥只在 Worker"的约定，要用就得改成经 Worker 调用，并且会多一次模型请求。

## 后续阶段

按顺序各自单独设计：点击检测驱动的分步教学；图形跟随滚动；用户圈画作为上下文；手绘风格。
