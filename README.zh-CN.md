# AI Usage(中文说明)

**仅支持 macOS。** 一个菜单栏小工具,不用打开设置页,就能直接看到 **ChatGPT(Codex)** 和 **Claude** 的用量。

[English](README.md)

![带水位仪表的窗口](docs/window.webp)

| 悬停卡片 | 齿轮菜单 | 设置(窗口里) |
| --- | --- | --- |
| ![悬停卡片](docs/hover-card.png) | ![齿轮菜单](docs/menu.png) | ![设置](docs/settings.png) |

**Dock 图标**:显示你选的一个数字,左边是 ChatGPT,右边是 Claude。

![Dock 图标](docs/dock-icons.png)

- **鼠标悬停**菜单栏的仪表图标,弹出快速卡片;**点击**打开带水位仪表的窗口。
- 可选的 **Dock 图标**,显示你选的一个数字(例如 ChatGPT 5 小时剩余)。
- 菜单栏文字可选:只显示图标 / 简短 / 完整。
- 只读:不会发送任何聊天消息,所以查看用量不会消耗用量。

## 为什么做这个

**每次想看一下 AI 用量,都要点两次、等页面加载、再退出?**

我用 ChatGPT 或 Claude 写代码时,总担心额度烧得太快,想随时看一眼,可每次都要打开设置页、等它慢慢加载、再关掉,很烦。AI Usage 把两边的用量放进菜单栏,鼠标一悬停就能看到。

> 非官方项目,与 OpenAI、Anthropic 无关。截图仅为示例,你的数字会不同。

## 开始前需要什么

| 需要 | 原因 | 怎么获得 |
| --- | --- | --- |
| **macOS 13 或更新** | 用 SwiftUI 编写 | 苹果菜单 → 关于本机 |
| **Apple 命令行工具**(一个小型开发工具包,**不是**完整的 Xcode 应用) | 用来编译,免费,不需要 Apple 账号 | 打开**终端**,运行 `xcode-select --install`(已经装过的话它会告诉你) |
| 已登录的 **ChatGPT 桌面版** | ChatGPT/Codex 数字的来源 | 安装并登录 |
| 已登录的 **Claude Code** | Claude 数字的来源 | 见下面第 3 步 |

两个都用不是必须的,只用一个也行,另一个会显示提示。

> **终端在哪?** 按 `Cmd + 空格`,输入 `Terminal` 或"终端",回车。把下面的命令粘贴进去即可。

## 安装步骤

**1. 获取代码**

```bash
git clone https://github.com/letty-lin/ai-usage.git
cd ai-usage
```

或者在 GitHub 点 **Code → Download ZIP**,解压后在终端输入 `cd `(后面有空格),把解压出的文件夹拖进终端窗口,回车。

**2. 编译**

```bash
./build.sh
```

不到一分钟,会生成 `build/AI Usage.app`。如果提示找不到 `swiftc`,先运行 `xcode-select --install`,装完再试。自己编译的 app,macOS 不会弹"未知开发者"警告。

**3. 登录 Claude Code(想看 Claude 数字才需要)**

```bash
claude
```

进去后输入 `/login`,选择你的 Claude 账号(不是 API key),在浏览器里完成登录,再输入 `/exit`。只看 ChatGPT 可以跳过这一步。

**4. 打开**

```bash
open "build/AI Usage.app"
```

第一次会弹出钥匙串授权,询问是否允许读取 **"Claude Code-credentials"**,请选**允许**(或"始终允许")。这是 app 读取你的 Claude 登录信息,去向 Anthropic 查询用量。菜单栏会出现仪表图标,完成。

可选:把 app 拖进"应用程序"文件夹;想开机自启,到 **系统设置 → 通用 → 登录项** 添加。

## 怎么用

- **悬停**图标 → 快速卡片
- **点击**图标 → 水位仪表窗口
- **刷新箭头** → 立即刷新
- **齿轮**(窗口右下角)→ 设置:菜单栏文字、是否显示 Dock 图标、Dock 显示哪个数字、复制诊断信息、自动续期 Claude 登录

## 常见问题

**刷新会消耗用量吗?** 基本不会。ChatGPT 的数字来自本地工具,只报告限额;Claude 的数字来自一个用量页面,不是聊天请求。唯一的例外是下面的"自动续期":Claude 登录过期时,它会发一条极短的 `hi`,可以关掉。

**安全吗?** Claude 登录令牌从钥匙串读取,只用于向 `api.anthropic.com` 发一次请求,不保存,也不发给别处。源码只有一个文件 [src/main.swift](src/main.swift),可以自己看。

## Claude 这部分是怎么工作的

app 自己没有 Claude 账号密码,它借用 **Claude Code** 已经存在你 Mac 钥匙串里的登录。

1. 从钥匙串读取登录令牌(条目 **"Claude Code-credentials"**)。
2. 用令牌向 Anthropic 的用量接口发一次请求并显示结果。这个接口没有官方文档,以后可能变化。
3. 这个令牌只有**几个小时**有效期,而且只有 Claude Code 会去刷新它。所以你一段时间没用 Claude Code,令牌就过期了。
4. 过期时,app 会在后台运行一次 `claude -p "hi" --model haiku`。Claude Code 在运行时顺便把令牌续期,app 再重新读取钥匙串。app 自己从不刷新或改写令牌。

代价和触发条件:
- 只在令牌过期时才运行,且最多每 10 分钟一次。每次发一条很短的消息,用最便宜的模型,消耗的用量可以忽略。
- 需要电脑上有 `claude` 命令(装 Claude Code 就有)。找不到或失败时,app 会提示你自己在终端运行 `claude -p hi`,再点刷新。
- 不想要这个行为:关掉 **齿轮 → Auto-renew Claude login**。之后 app 不会启动 Claude Code,登录过期时你自己运行 `claude -p hi` 即可。
- 想在命令行检查续期这一步:`build/AI Usage.app/Contents/MacOS/AIUsage --renew-test`(不会输出任何密钥)。

## 常见提示与解决

| 看到的提示 | 意思 | 解决 |
| --- | --- | --- |
| `HTTP 429 – Rate limited` | 请求太频繁被限速 | 等几分钟,app 已自带限频 |
| `Claude's login expired … couldn't be renewed automatically` | Claude 登录令牌只有几小时有效期。app 平时会自动运行一次很小的 `claude -p hi` 来续期(可在齿轮菜单关掉 *Auto-renew Claude login*)。这次续期失败了,比如没装 `claude` 或已登出 | 终端运行 `claude -p hi`(已登出则运行 `claude` 再 `/login`),再点刷新 |
| `Allow Keychain access...` | 没找到登录或钥匙串被拒绝 | 做第 3 步,弹窗时选允许 |
| `Codex not found` | 没装 ChatGPT 桌面版或没登录 | 安装并登录 |

## 适配你自己的订阅

ChatGPT 和 Claude 的订阅类型都不同(月度美元额度、5 小时/每周限额、仅 API 等),这个 app 每边只在**一种**账号上测试过:ChatGPT Edu,以及有月度美元额度的 Claude。有些订阅可能还有**每日或每周**的额度:Claude 的用量接口里有 `extra_usage.daily` 和 `extra_usage.weekly` 字段(我测试的账号里是空的),这个 app 目前不读它们。与其瞎猜,不如让 AI 帮你改。代码只有一个文件,约 450 行,交给 AI 很省 token。

1. 打开 app 窗口,点齿轮 → **Copy diagnostics**。它复制 ChatGPT(Codex)和 Claude 两边接口返回的**字段名和类型**,不含数值,也不含登录令牌。
2. 把 `src/main.swift`、诊断信息和下面的提示词一起交给 AI 助手:

   > 这是一个单文件的 macOS 菜单栏 app,显示 ChatGPT 和 Claude 的用量,原本为有月度美元额度的 Claude 订阅写的。我的 ChatGPT 和 Claude 用量接口返回的字段结构如下:`<粘贴诊断信息>`。请修改 `fetchCodex`、`fetchClaude`、仪表卡片、菜单栏文字和 Dock 数字选项,让它适配我的订阅,其他部分保持不变。

3. 再运行 `./build.sh` 并打开。

**千万不要把登录令牌或钥匙串内容发给 AI。** 诊断按钮就是为了避免这一点。

Claude 部分用的是 Anthropic 的**未公开接口**,可能随时变化或失效。欢迎提交 PR 支持更多订阅类型。

## 许可证

MIT,见 [LICENSE](LICENSE)。
