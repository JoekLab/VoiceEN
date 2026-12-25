<p align="center">
  <img src="assets/voiceen.png" width="128" height="128" alt="VoiceEN 应用图标">
</p>

<h1 align="center">VoiceEN · 边说边译写</h1>

https://github.com/user-attachments/assets/7257d123-c9f4-46a9-8d9f-1af6f3552413

[下载有声演示视频（MP4，40 秒）](https://raw.githubusercontent.com/JoekLab/VoiceEN/main/assets/VoiceEN-demo.mp4)

**边说边译写：对着 Mac 电脑说中文，VoiceEN 会把英文译文直接填进当前输入框。无需切换窗口，也不用手动复制粘贴。**

1. **本机离线翻译**<br>
   下载好系统语言包就能用，不要密钥，完全免费

2. **接 AI 大模型翻译**<br>
   填自己的 API Key，支持 OpenAI 和兼容接口，AI 出错会自动退回本机翻译

3. **两种语气随时切**<br>
   「日常聊天」适合聊天回帖，「商务英语」适合客户和工作邮件

4. **不只是 X**<br>
   聊天、写邮件，只要光标能放进去的输入框基本都能用

比如，有人发帖分享了一个解决办法。你点进回复框，**短按一下 Ctrl，立即松开**。等看到「请说普通话」再开口，说完再短按一下 Ctrl。说话时手离开按键，别连按两下。

> **你说**　「我也遇到了这个问题，你的办法管用，谢谢！」
>
> **回复框里出现**　I had the same issue. Your fix worked for me. Thanks!

你可以直接修改译文，确认后再点发送。VoiceEN 不会自动发帖。

**[下载 VoiceEN 1.4.4 安装包（DMG）](https://github.com/JoekLab/VoiceEN/releases/download/v1.4.4/VoiceEN-1.4.4-macOS-arm64.dmg)** · [备用 ZIP](https://github.com/JoekLab/VoiceEN/releases/download/v1.4.4/VoiceEN-1.4.4-macOS-arm64.zip) · [版本说明](https://github.com/JoekLab/VoiceEN/releases/tag/v1.4.4)

适用于 **Apple 芯片 Mac（M 系列）和 macOS 26 或更高版本**。下载后无需编译。应用采用本地签名，尚未经过 Apple 公证，首次打开请看[安装说明](#安装)。

## 1.4.4 新增自定义词库

把常说的名字、容易听错的词和常用回复存进 **译 → 自定义词库…**。点「新增词条」，选好类型，填写两栏，按 ⌘S 保存。下次口述就会生效。

| 类型 | 例子 | 什么时候生效 |
| --- | --- | --- |
| 固定译名 | 口述中译英 → VoiceEN | 单独说或放在句子里，都能保留指定的英文拼写和大小写 |
| 纠正误听 | 快考同 → 快考通 | 在本机识别后纠正，也能接着匹配固定译名 |
| 快捷短语 | 会议确认 → Thanks, see you at the meeting! | 只在整句口令匹配时展开，在长句中提到它不会触发 |

例如，再加一条固定译名「快考通 → Quick Pass Exam」。如果「我用快考通准备考试」被识别成「我用快考同准备考试」，VoiceEN 会先纠错，再保留英文名。本机翻译示例为 *I use Quick Pass Exam to prepare for the exam.*

在「本机试一试」输入文字，就能预览已保存词条的替换效果。预览不录音、不联网，也不翻译整句。

<img src="assets/voiceen-vocabulary.png" width="760" alt="自定义词库窗口展示固定译名、纠正误听和整句快捷短语的本机预览">

## 怎么知道已经开始录音？

**短按 Ctrl，松手说话，说完再短按一次。** 等屏幕上方出现红点和计时，再开始说普通话。讲话时看音量条是否随声音变化，也可以核对译文会写入哪个应用。

<img src="assets/voiceen-recording.png" width="460" alt="VoiceEN 录音浮窗，显示麦克风音量、录音时长、目标应用和短按 Ctrl 结束的提示">

结束后，浮窗会显示识别、翻译和写入进度。如果正在等待钥匙串响应，VoiceEN 会单独提示。录音太短或声音很轻时，请按浮窗提示重试。[查看完整使用说明](使用说明.md)

## 聊天和写邮件也能用

VoiceEN 常驻 Mac 菜单栏，可以和你现有的输入法一起用。回复消息或写邮件时，同样可以说中文，让英文出现在光标处。

在聊天框里说「不急，你有空了发我就行。」两种 AI 风格可以这样表达。

| 风格 | 适合的场合 | 英文示例 |
| --- | --- | --- |
| 日常聊天 | 朋友聊天、即时消息 | No rush. Just send it over when you get a chance. |
| 商务英语 | 客户沟通、工作邮件 | There’s no rush. Please send it when you have a moment. |

这是风格示例，实际措辞取决于所选模型。两种提示词都要求保留原意、人名、数字、时间和否定语气。说出一个问题时，模型应把它译成英文问句，不代你回答。

## 安装

1. 下载上方 **DMG**，双击打开，把「口述中译英.app」拖到旁边的 **Applications（应用程序）** 文件夹。升级时先退出旧版。
2. 弹出磁盘映像，从「应用程序」打开「口述中译英」。选择 ZIP 的用户可直接解压，将里面的应用拖入「应用程序」后打开。两种格式任选一种即可。
3. 在屏幕顶部菜单栏找到 **「译」**，按下方「第一次使用」完成授权。

如果 macOS 提示无法验证开发者，请先核对下载来源和 [SHA-256 校验值](https://github.com/JoekLab/VoiceEN/releases/download/v1.4.4/SHA256SUMS.txt)。确认信任此版本后，可按 [Apple 官方说明](https://support.apple.com/zh-cn/102445) 在「系统设置 → 隐私与安全性」中查看「仍要打开」选项。如果系统提示应用已损坏或包含恶意软件，请停止安装。

<details>
<summary>开发者选读 · 从源码构建</summary>

准备带有 macOS 26 SDK 的 Xcode 或 Command Line Tools。本版本用 Swift 6.3.2 和 macOS 26.5 SDK 验证。请在登录桌面后的终端中执行，构建脚本会用独立的临时剪贴板做测试。

```bash
git clone https://github.com/JoekLab/VoiceEN.git
cd VoiceEN
bash build.sh
open build
```

也可以从 GitHub 的 **Code → Download ZIP** 下载源码，解压后在项目目录执行最后两行。把生成的 `build/口述中译英.app` 拖到个人「应用程序」文件夹。升级时先退出正在运行的旧版。

</details>

## 第一次使用

1. 打开 **译 → 设置与权限**。允许麦克风用于口述，允许辅助功能用于监听单独短按的 Ctrl 和向原输入框写入文字。
2. 点 **译 → 检查离线语言包**。所有模式都需要本机普通话识别资源。使用本机翻译或自动回退时，还需要在 **系统设置 → 通用 → 语言与地区 → 翻译语言** 下载简体中文和英语（美国）。首次下载需要联网。
3. 点 **译 → 测试直接输入…**，选择「Chrome 网页」或「桌面输入框」。看到固定示例 *The meeting starts at three.* 即可核对写入效果。测试只用专用输入框，不开麦克风，也不请求 AI。
4. 在要写英文的地方点一下，等光标出现，再按下表操作。

| 操作 | 效果 |
| --- | --- |
| 单独短按左侧或右侧 Ctrl 并立即松开 | 开始口述。看到「请说普通话」后开口，最长 60 秒 |
| 说完再短按一次 Ctrl | 结束录音并翻译。保持原窗口和光标位置，等待英文出现 |
| 录音或翻译时按 Esc | 取消本次操作 |
| 点击菜单栏「译」 | 切换翻译模式，查看最近译文，或更改登录启动设置 |

如果输入框里选中了文字，译文可能会替换选区。浮窗会显示目标应用、译文和写入状态。VoiceEN 不会自动按回车发送消息。请在发送前检查人名、数字、日期和语气。

## 选用 AI 翻译

本机模式可以直接用。想调整英文风格时，打开 **译 → AI 翻译设置…**。

1. 选择「日常聊天」或「商务英语」。
2. 选择服务，填入该服务实际支持的模型 ID。模型 ID 要与服务商提供的拼写完全一致，包含大小写、数字和连字符。
3. 只在应用内的 **API Key** 密码框填入自己账号的密钥，省略 `Bearer` 前缀。
4. 点「测试连接」查看固定例句的真实译文。测试不会保存新设置，确认后点 **保存并启用**。以后可以直接在「译」菜单切换两种风格或回到本机翻译。

| 服务 | 如何填写 |
| --- | --- |
| OpenAI 官方 | 地址预设为 `https://api.openai.com/v1`，模型可改为账号能够使用的 Chat Completions 模型 |
| OpenAI 兼容接口 | 填写服务商给出的 HTTPS 基础地址或完整的 `/chat/completions` 地址。服务需支持 Bearer 鉴权和非流式 Chat Completions |

只填域名时会补上 `/v1/chat/completions`。带路径的基础地址会补上 `/chat/completions`。请核对域名，不要在地址中加入密钥或查询参数。工具会拒绝重定向。

测试和 AI 翻译可能产生 API 费用。默认开启「AI 翻译失败时自动改用本机翻译」，回退时浮窗会标明「已改用本机」。取消勾选后，请求失败只显示错误。

**每次都弹出钥匙串授权窗口？** AI 翻译每次都会从本机登录钥匙串读取该接口的密钥。若弹窗显示「口述中译英」请求访问 `local.qk.SpeakMandarinToEnglish.AI.provider`，请先确认是你刚发起的操作。信任当前版本时，可在系统弹窗里输入登录钥匙串密码，选「始终允许」（Always Allow）。「允许」（Allow）只对这一次有效。更换本地签名版本后可能需要重新确认。[Apple 的说明](https://support.apple.com/zh-cn/guide/keychain-access/kyca1243/mac)

## 译文没有出现在输入框里怎么办？

- **显示「已尝试输入」** 时，先看原输入框。工具未能确认结果，为防重复不会自动再写一遍。若确实没有英文，保持原光标位置，浮窗出现「再试输入」时可点一次，无需再录音或请求 AI。
- **显示「未写入」** 时，检查是否切换了窗口、输入框或光标位置。密码框、终端及部分自定义编辑器不支持自动输入。可以点「复制英文」，回到目标位置按 ⌘V。
- **Ctrl 没反应** 时，确认是单独短按并松开，检查「译 → 设置与权限」。重新构建或升级后，macOS 可能要求重新授权。若辅助功能开关已开但应用仍显示待授权，可移除这一条，再添加实际运行的新版应用。
- **显示「正在重连语音服务」** 时，VoiceEN 会自动重试。还没开始录音时，请等「请说普通话」出现。录音结束后，VoiceEN 会用同一段录音重试，无需重说。请把光标留在原处，按 Esc 可取消。如果复查后仍提示缺少语音包，再点「译 → 检查离线语言包」。
- **AI 连接失败** 时，先检查服务地址、模型 ID、账号权限及额度。测试连接只发固定例句。反馈问题时请隐去密钥和私人消息。

## 数据如何处理

- **录音** 在 Mac 上用 Apple SpeechAnalyzer 识别，应用不保存录音文件或听写日志。本机模式用 Apple TranslationSession 翻译。
- **自定义词库** 保存在本机偏好设置中，请勿存放密码或密钥。单独说出固定译名或整句快捷口令时，直接在本机生成结果，无需请求翻译或读取 AI 密钥。
- **AI 模式** 向你选择的服务发送经词库处理的文字、风格提示、模型和鉴权信息。纠错后的内容可能出现在请求中。匹配到的固定译名会先换成临时标记，翻译后在本机还原。整本词库、录音和原输入框正文不会随请求发送。服务商可能按自己的政策处理请求。涉及敏感信息时可切回本机模式。
- **密钥** 按最终接口地址分别存入本机登录钥匙串。已保存的密钥留空即可沿用，更换地址不会把旧密钥带到新服务。可在原接口的设置中点「删除密钥」。每位使用者应使用自己的密钥，不要把它写入源码、配置示例、截图或 Issue。
- **自动输入** 优先向原控件写入或调用粘贴。临时粘贴会尽量恢复原剪贴板，并保留期间新复制的内容。剪贴板受保护或无法安全恢复时，可改为逐字输入。手动点「复制英文」会替换剪贴板内容。
- **最近译文** 在内存中保留约两分钟，可从「译」菜单查看或复制。偏好设置会记录所选模式、模型、接口地址和最近一次写入状态，不保存译文正文。

## 源码与测试

| 文件 | 负责的功能 |
| --- | --- |
| [App.swift](App.swift) · [CtrlTap.swift](CtrlTap.swift) | 菜单栏、快捷键、口述流程和取消操作 |
| [Engine.swift](Engine.swift) · [ProgressBanner.swift](ProgressBanner.swift) | 录音、音量检测、本机识别、系统翻译和进度浮窗 |
| [SpeechService.swift](SpeechService.swift) · [SpeechWorker.swift](SpeechWorker.swift) | 本机语音服务连接、超时和自动重试 |
| [TranslationPlan.swift](TranslationPlan.swift) · [AIClient.swift](AIClient.swift) | 两种风格的提示词、接口请求、结果校验和本机回退 |
| [Vocabulary.swift](Vocabulary.swift) · [VocabularyEditor.swift](VocabularyEditor.swift) | 自定义词库、纠错、固定译名、快捷短语和本机预览 |
| [AISettings.swift](AISettings.swift) · [APIKeyStore.swift](APIKeyStore.swift) | 设置窗口和钥匙串 |
| [Target.swift](Target.swift) · [TemporaryPaste.swift](TemporaryPaste.swift) | 原输入框定位、光标检查、直接输入和剪贴板恢复 |
| [Preview.swift](Preview.swift) · [InputCheck.swift](InputCheck.swift) | 译文预览、重试和专用输入框测试 |

`bash build.sh` 会运行词库匹配与存储、语音重连、音量检测、快捷键、独立剪贴板、模拟 API 和翻译模式测试，无需真实密钥。构建完成后可运行 `build/testVocabularyLocal` 用已安装的离线语言包检查固定译名和本机回退，运行 `build/testProgress --panels` 检查录音与进度提示，或运行 `build/testEditor`，用专用窗口检查连续输入、选区替换和焦点保护。更多测试和卸载步骤见[使用说明](使用说明.md)。
