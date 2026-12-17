# Compositor MCP

支持 MCP（模型上下文协议）的 AI 应用——比如 ChatGPT、Claude、Claude Code 和 Antigravity——可以直接在 Compositor 里干活：
新建和打开工程、加图层、加文字和形状、绘制、调色、加蒙版、预览、导出和保存。
它们操作的就是你眼前这个编辑器，也走它正常的撤销历史。

> 英文版见 [docs/mcp.md](mcp.md)。

## 连接

1. 在 **Compositor → 设置 → 通用** 里打开 **允许 MCP 控制**。
2. 在 **把 Compositor 添加到你的 AI 应用** 下面：
   - **ChatGPT**：点 **连接**，然后退出并重新打开 ChatGPT。Compositor 会留一份 ChatGPT 原始设置的备份；
     点 **断开连接** 会把 Compositor 从 ChatGPT 的设置里移除。
   - **Claude**：点 **连接**，然后在 Claude 里点 **安装**。要移除它，请前往 Claude 的「设置 › 插件」。
   - **Claude Code**：点 **复制设置命令**，粘贴到终端里执行。
   - **Antigravity**：点 **连接**，然后在 Antigravity 里刷新 MCP 服务器或重启 Antigravity。Compositor 会留一份
     Antigravity 原始设置的备份；点 **断开连接** 会把 Compositor 从 Antigravity 的设置里移除。
3. 让你的 AI 应用在 Compositor 里做点什么。

每次连接都会启动 `compositor-mcp`——Compositor.app 内部自带的一个小程序，所以不需要额外安装任何东西。
如果 Compositor 被移动过（比如挪进了「应用程序」），重新连接一次即可；Claude 的扩展会自动找到 Compositor 在哪。

如果「允许 MCP 控制」是关的，Compositor 会在 AI 应用第一次尝试使用时弹窗询问，并记住你的选择。
关掉它会挡住新的请求，包括来自仍在运行的 AI 应用。

Compositor 运行在 macOS 的应用沙盒里，不会碰到其他应用的文件。为了让上面那几个按钮能用，
沙盒只开了很窄的例外：可以修改 ChatGPT 的设置目录（`~/.codex`）和 Antigravity 的设置目录（`~/.gemini/config`），
以及读取 Claude 的扩展目录和设置文件，仅此而已。
Claude Code 需要在终端里执行一条命令，沙盒不允许，所以只能让你手动粘贴。

## 它是怎么工作的

AI 应用启动 `compositor-mcp`，通过标准输入输出与它对话。它每用一个工具，就往一个只有你的 macOS 账户能读的
私有目录（`/private/tmp/compositor-mcp-<你的用户 ID>`）里写请求，然后在 Compositor 里打开它——
必要时还会把它拉到前台——接着打开请求附带的文件（比如要导入的图片）。Compositor 在同一个目录里写回答案。
「在 Compositor 里打开文件」正是沙盒应用被允许读取文件的方式，所以 `compositor-mcp` 跑在沙盒之外。
它只读被要求导入或打开的文件，也只写到被要求写导出和副本的地方，从不覆盖已有文件。

这里没有网络连接、没有监听端口、没有后台服务，两次请求之间 Compositor 里什么都不运行。
工程里也不存放任何 MCP 数据。这个开关对你 macOS 账户下的所有 AI 应用都生效，
所以只连接你信任的 AI 应用。

## 典型流程

1. 调用 `list_projects`。挑一个标签页，如果它不是当前标签页，先调用 `select_project`。
   用 `new_project` 新建空白画布，用 `open_project` 打开已保存的工程。
2. 调用 `get_project` 拿到画布尺寸、图层 ID、图层顺序和当前设置。大多数工具都要用当前工程的 ID。
   如果中途有人切换了标签页，后续调用会被拒绝，直到你再次调用 `select_project`。
3. 导入素材、加文字或形状、绘制、变换图层、改外观，或者处理蒙版和选区。
   `list_commands` 和 `run_command` 能触达编辑器的「图像」「图层」「选择」「滤镜」「视图」菜单以及各个工具。
   如果某个命令会打开面板或对话框，Compositor 会跳到前台，等你处理完。
4. 调用 `preview` 看画布。用 `undo` 和 `redo` 撤销重做，`export_png` 导出扁平图，
   `save_project_copy` 存一份带图层的副本。`save_project` 保存的是已经有文件名的工程；
   想在新文件里继续干活，就先存副本再打开。

GIF 和视频会作为动画图层导入。GIF 的帧和时序有各自的工具。视频仍然链接着原始文件，
用应用里的时间轴播放和拖动。

当别的工具或对话框还在使用时，Compositor 会拒绝编辑。有些导入（比如包含转换选项的 Photoshop 文件）需要你在应用里操作。
如果某次调用超时了，先看看工程的状态再重试。

## 无人值守 RAW 导入

在调用 `import_media` 时省略 `raw` 参数，会照常打开显影弹窗让你手动调整设置。传入 `"raw": {}` 则会跳过弹窗，直接按相机拍摄时的原始设置显影，或者单独覆盖各项参数。例如，下面的参数会将曝光提高 0.3 EV 并把 Boost 设为 0.95：

```json
{
  "project_id": "b9fa0039-c316-414d-a2ce-dafcb968037a",
  "path": "/Users/me/Photos/DSC_1234.NEF",
  "raw": { "exposure": 0.3, "boost": 0.95 }
}
```

请使用当前活动工程 ID 与本地 RAW 文件路径。导入结果是全分辨率 16 位图层；批量处理时逐个文件调用即可。

| 字段 | 允许取值 |
| --- | --- |
| `exposure` | −3 到 3 EV |
| `temperature` | 2000 到 12000 K |
| `tint` | −150 到 150 |
| `boost`、`noise_reduction` | 0 到 1 |
| `lens_correction`、`highlight_recovery` | `true` 或 `false` |

降噪、镜头校正和高光恢复是否可用取决于相机支持情况。传入不支持或非法的字段会返回指明该字段的错误；对非 RAW 文件传入 `raw` 参数也会报错。
