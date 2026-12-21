# Pyramid iOS 开发工作日志与跨会话交接

> 本文件是 Pyramid iOS 跨 ChatGPT 对话的项目恢复入口。每次新对话恢复工作时，先读本文件，再核对 GitHub `main` 最新提交、相关源码、规格和 Actions；不能只凭旧聊天摘要继续开发。
>
> 最后更新：2026-12-21（UTC+8）

## 1. 项目与协作约定

- 主仓库：`wurishen/pyramid-ios`（https://github.com/wurishen/pyramid-ios）。
- 只在 `main` 上直接工作；用户是个人开发者，不采用分支、PR、合并工作流。
- 用户只有 iPhone，没有电脑。优先通过 GitHub Actions 的 macOS/Xcode 环境验证和构建，目标是提供可供用户后续签名安装的 IPA。
- 不得把未执行或未通过的测试、构建、安装、截图检查描述为成功。

## 2. 不可偏离的产品方向

Pyramid 是原生 iOS 酒馆客户端，界面和渲染以 SwiftUI 为主。

- 渲染核心是**通用角色卡呈现映射**：尽可能把角色卡自带的 HTML/CSS 结构、布局、视觉样式和动态效果映射为原生 SwiftUI 表现。
- 不擅自设计或内置装备栏、人物属性面板、血条、固定状态栏等特定游戏 UI。角色卡作者定义什么，才尝试呈现什么。
- 不以 WebView、浏览器、DOM 或执行任意网页 JavaScript 作为渲染替代方案。
- 对不支持、无法安全转换或解析失败的内容，优先保留原始内容/可见残余，不得静默吞掉，也不得用自创面板替换。
- 动态表现应服务于角色卡原有设计；新增功能必须考虑与角色卡动画/预设的冲突，并在适当时提供用户可控开关。
- 验收应使用真实角色卡内容进行对照，而不是只验证人为编造的固定面板。

## 3. 每次工作必须遵循的流程

1. **恢复**：先读本文件；查看 `main` 最新 SHA、最近提交和未完成的 Actions；再读相关源码、`README.md`、`docs/SPEC.md`、`docs/KNOWN_ISSUES.md` 及相关专题文档。
2. **确认**：区分已实现、仅有设计/测试、CI 已验证、尚未验证的事项。旧文档若与本文件或用户后续明确决策冲突，以用户最新决策和当前源码为准。
3. **实现**：围绕用户当前优先级做最小、可验证的改动；不改变产品方向。
4. **验证**：运行可用的 Swift 测试、SwiftLint、Xcode 构建和必要的 UI/真机相关检查；逐项记录结果。不能把 simulator build 等同于真机安装验收。
5. **提交**：直接提交到 `main`。每次代码/配置提交后，必须追加本文件日志并再提交一次日志更新；不创建分支或 PR。
6. **交接**：记录 commit SHA、改动文件、验证结果、Actions run、产物、遗留问题和下一步。新对话从本文件恢复后仍需核对最新仓库状态。

## 4. 当前已核实状态（2026-12-21）

### 仓库基线

- 当前核对的 `main` HEAD：`6c44d1659339f406ef58b64100636d2dbe59a142`。
- HEAD 提交信息：`Fix simulator UI audit device selection`。
- 前序相关提交：
  - `a7c6fc2ab7863763e9ca42805e2cd1d1f0460cf3`：加入 UI audit 截图流程/产物。
  - `01020db26a3b8e71f11913b172569b29342cd14c`：加入 DEBUG UI audit 启动参数。
  - `9f3714696161581b8804a2587cd39bed57903f74`：动态演出解析回归测试。
  - `ef1116b83e1634be40852bd29382b696fdc51303`：动态演出卡视觉增强及 token 设置文案。
  - `325677bfe9c4f073376bdbe4f427e43b7ef03a5b`：AI 动态演出初版（历史提交，需结合后续提交理解）。

### AI 动态演出

- `AppSettings.aiDynamicPerformanceEnabled` 使用 `@AppStorage`，默认值为 `false`；功能仅在用户主动开启时参与请求提示词。
- 这是可选的演出辅助能力，不得覆盖或取代角色卡自身的 HTML/CSS 动画。
- 后续继续验证关闭时无额外提示词注入、开启时 token 增量可控，并确保 malformed/未知标记不丢失。
- 具体解析行为以当前实现和回归测试为准；不要把测试覆盖范围误称为所有角色卡兼容。

### UI 截图工作流与最新 CI

- `.github/workflows/ios.yml` 已包含三个并行 job：`lint`、`build`、`release`。
- `build` job 在模拟器构建成功后，启动模拟器并尝试截取聊天首页和设置首页两张截图，上传为 `Pyramid-UI-Audit`。
- 最新 HEAD 对应的 push workflow run：[#50725736554](https://github.com/wurishen/pyramid-ios/actions/runs/50725736554)。
- 已核实该 run 的三个 job 均为 `success`：`build`、`lint`、`release`。
- 已核实该 run 存在且未过期的 artifacts：
  - `Pyramid-UI-Audit`（截图产物，约 0.50 MB）
  - `Pyramid-xcarchive-unsigned`（未签名 archive，约 2.61 MB）
  - `Pyramid-ipa`（IPA 产物，约 2.57 MB）
- **重要：截图产物已生成并上传，不代表已经完成视觉审查。** 本日志建立时尚未逐张打开截图检查；目前截图脚本只覆盖聊天首页和设置首页，不覆盖所有分页、子页面、弹窗和完整交互路径。
- Release job 成功且上传了 IPA artifact；用户真机安装/签名验收尚未在本次记录中验证。

## 5. UI 全面巡检待办

用户要求检查主页、每个分页及细节；不需要按特定 iPhone 型号或屏幕尺寸配置巡检设备。

建议按以下区域逐页检查并记录截图/问题：
- 聊天主页：导航/角色栏、消息卡片、Markdown、输入框、工具栏、底部 Tab。
- 会话列表、会话详情、快速切换、消息编辑/删除等弹层。
- 角色卡列表、导入、新建、编辑、头像和高级字段。
- 世界书列表、搜索、绑定、条目编辑、导入/导出。
- 预设列表、预设编辑、采样参数、正则绑定。
- 正则脚本列表、编辑和导入。
- 设置主页面及所有子页面：用户、API/模型、渲染、动态演出、上下文、界面、数据、关于。
- 文件选择器、确认框、开场白选择器等弹窗。
- 检查页面结构、导航层级、滚动、键盘遮挡、安全区、长文本、空状态、加载/错误状态、控件触控区域和视觉一致性；不把特定设备尺寸适配作为专项任务。

**当前状态：** 已下载并逐张查看最新 CI 的两张首页截图。聊天页截图为全新安装/空会话状态（未绑定角色、无消息），可确认空状态、输入区和底部 Tab 已显示；设置页可见用户、角色卡、API、世界书、预设、正则脚本、渲染、AI 动态演出、上下文、界面、数据、关于等入口。两张图均未见明显裁切，但不能据此判断子页面、键盘、长内容或实际聊天卡片布局。截图分辨率为 1206×2622，工作流优先选择 iPhone 16 Pro，因此还没有在用户的 iPhone 11 尺寸级别设备上完成适配验收。下一步改用 iPhone 11 模拟器并扩展分页截图。

## 6. 其他已知技术债

以 `docs/KNOWN_ISSUES.md` 当前版本为准，重点包括：
- 持久层从整份 JSON/UserDefaults 迁移到 SwiftData 尚未完成。
- WorldBookEntry V3 字段编辑 UI 尚缺。
- Character V3 的 character_book / depth_prompt / regex scripts 编辑面板尚缺。
- 世界书概率门控使用 Swift Hasher，跨进程稳定性有问题。
- ChatMessage role 尚不完整支持 system。
- `<UpdateVariable>` JSON Patch 失败时仍可能整块降级为文本。
- 手写 Markdown parser 对嵌套列表/表格支持有限。
- 备份导出是否包含完整 MVU 变量树需继续核查。

这些是已有文档列出的技术债，修复前必须先核对当前代码，避免重复修复已解决的问题。

## 7. 下一步工作顺序

1. 继续扩展 UI audit 截图覆盖范围到主要分页/子页面、编辑器和弹窗；仅用于测试的导航入口不得污染正式产品 UI。
2. 逐页检查信息层级、导航关系、交互流程、滚动与键盘行为，形成问题清单并修复真实问题。
3. 继续以真实角色卡为样本，检查通用 HTML/CSS 原生映射、动画和未知内容保真，不引入固定游戏面板。
4. 每次代码或配置提交后，立即更新并提交本工作日志。

---

## 8. 追加工作记录

### 2026-12-21 — 建立跨会话工作日志

- 初始记录基于已核对的 `main` HEAD `6c44d165`、`README.md`、`docs/SPEC.md`、`docs/KNOWN_ISSUES.md`、`Pyramid/AppSettings.swift` 和 `.github/workflows/ios.yml`。
- 核实最新 Actions run `50725736554` 的 lint/build/release 全部成功，并核实 UI audit、unsigned archive、IPA 三个 artifacts 存在。
- 本次只建立交接文档；尚未下载/查看截图，未进行 UI 视觉验收，也未进行真机安装验收。
- 初始工作日志创建提交：`f2db866422bfb9cac5fd60da7873116dc88cb41f`（随后本次记录补充提交继续更新该文件）。


### 2026-12-21 — 下载并查看首轮 UI 截图

- 下载并解压 Actions artifact `Pyramid-UI-Audit`，确认包含 `01-chat.png` 与 `02-settings.png` 两张 PNG。
- 已实际查看两张截图。聊天页为未绑定角色、没有消息的空状态；设置首页各主要分组和入口可见。当前截图未覆盖聊天消息卡片、角色卡/世界书/预设等子页面、键盘或弹窗。
- 截图像素为 1206×2622；当前工作流脚本优先选择 iPhone 16 Pro。用户实际设备为 iPhone 11 尺寸级别，后续必须增加/切换到 iPhone 11 模拟器验证，不能把本次截图当作小屏适配验收。
- 初步截图检查未发现首页控件明显被裁切；仅凭两张静态空状态截图不足以认定 UI 巡检完成。


### 2026-12-21 — 调整 UI audit 模拟器优先级

- 修改 `.github/workflows/ios.yml`：UI 截图优先选择 iPhone 11 模拟器；只有 runner 未安装该设备时才回退到 iPhone 16 Pro / iPhone 16，并在日志中输出实际设备名称和 UDID。
- 代码/配置提交：`fb04e47374734fbcf91a6b7441ca60b6e492fce9`。
- 本次提交触发的 Actions 尚待完成；是否成功识别并启动 iPhone 11，必须以该 run 的实际日志为准。


### 2026-12-21 — 扩展 DEBUG UI audit 页面入口

- 为模拟器 UI audit 增加仅 DEBUG 构建可用的启动路由，避免依赖人工点按导航：
  - 设置子页：用户、角色卡、API、世界书设置、世界书条目管理、预设、正则、渲染、AI 动态演出、上下文、界面、数据、关于。
  - 聊天相关：会话列表 sheet、快速切换浮层。
- `SettingsView` 根据 DEBUG 启动参数直接展示目标页面；正式产品不增加新的可见入口或功能按钮。
- `ios.yml` 现在尝试为聊天首页、设置首页、上述主要设置页、会话列表和快速切换浮层逐页截图。当前仍是空白数据状态，角色卡/世界书/预设列表会先验证空状态；真实数据项、编辑器、键盘和更多弹窗仍需后续覆盖。
- 相关代码/配置提交（按提交顺序）：
  - `2921433cb05c75a3a6891aaba5bb1497250b41e1` — ContentView 解析 DEBUG 路由并传入 SettingsView。
  - `8679409d02cc2331b47a591b2f1c4864366119db` — SettingsView 增加各主要设置页的 DEBUG 直达路由。
  - `bbc1a4b7887847f743a34b1cfe6c78a6d10582be` — ChatView 支持 DEBUG 直接打开会话列表。
  - `04a0607a5436a8dbcaab5b16b865d1cd6902bf11` — CI 扩展为多页面截图。
  - `349dce41c4106f1c5b18dfb5629f5a3276efe0fc` — 调整 SettingsView 审查分支缩进。
- 验证状态：提交后 GitHub Actions 已排队/运行；本记录写入时尚未取得最终 build/lint 结果，不能宣称编译通过。
- 本轮截图目标设备优先级也已改为 iPhone 11；对应配置提交 `fb04e47374734fbcf91a6b7441ca60b6e492fce9`，需从新 run 日志确认 runner 是否确实提供 iPhone 11 模拟器。


### 2026-12-21 — Android 文档同步状态

- 工作日志等 `docs/**` 更新触发了 `Sync docs to Android` workflow，但该 workflow 的 Android 仓库 checkout 连续失败，日志明确返回 `Bad credentials`。
- 失败 run：`50726794108`、`50726868896`、`50726936301`。这不是 iOS 编译失败；问题在 `ANDROID_SYNC_TOKEN` 对目标 Android 仓库的认证权限/有效性。
- 当前无法从本会话读取或修改 GitHub Actions Secret。需要仓库所有者在 GitHub 仓库设置中更新 `ANDROID_SYNC_TOKEN`，并确认它对 `wurishen/pyramid-android` 有写权限。iOS 主仓库的 `main` 提交不受此同步失败影响。


### 2026-12-21 — 按用户意见取消设备尺寸专项配置

- 用户明确表示无需关注特定 iPhone 尺寸，也不需要专门设置模拟器型号；IPA 安装后的界面通常会自适应。UI 巡检重点应放在各页面布局结构、导航、交互和真实功能问题，而不是设备尺寸对照。
- 已修改 `.github/workflows/ios.yml`，不再优先指定 iPhone 11 或回退 iPhone 16 Pro；截图步骤改为使用 runner 上第一个可用的 iPhone 模拟器，不以具体机型/尺寸作为验收条件。
- 配置提交：`1bb64d04ad0642f37de2b43998911a5c6d462702`。
- 前文中“改用 iPhone 11”是当时根据旧理解写下的计划，现由本条更正；后续不再执行设备尺寸专项测试。
- 本次配置提交触发的 Actions 结果待核实。
