# VS Code C++ 环境一键配置（Windows）

一个可复用的 PowerShell 终端程序：检查并安装 VS Code / MinGW-w64 编译器，生成 VS Code 的 C++ 编译与调试配置，并把 **F12** 绑定为“编译当前 C/C++ 文件生成 exe”。

> 程序本身只是工具；运行它才会检查并配置**当前**电脑。所有安装和修改都会先询问，被覆盖的文件都会自动备份。

## 下载

- **完整包（推荐）**：[vscode-cpp-setup-v1.0.0.zip](https://github.com/Lumina-2013/vscode-cpp-setup/releases/download/v1.0.0/vscode-cpp-setup-v1.0.0.zip)
- **单独下载**：`setup-vscode-cpp.ps1` 和 `一键配置文件夹.bat`（两个文件必须放在同一目录）
## 快速开始

双击 `setup.bat`（推荐，结束时窗口会暂停，方便查看结果）。

或者在 PowerShell 中运行：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\setup-vscode-cpp.ps1
```

在 VS Code 中**打开这个文件夹**（不要只打开单个 .cpp 文件），然后打开任意 `.cpp` / `.cc` / `.cxx` 文件，按 `F12` 即可在源文件旁生成同名 `.exe`。

## 给任意文件夹一键配置（推荐日常使用）

把要写代码的文件夹**直接拖到 `一键配置文件夹.bat` 上**即可。它会自动：

- 为目标文件夹生成 `.vscode` 配置（已有文件先备份）
- 使用 `-Yes` 自动确认安装 / 修改，不再逐项询问
- 最后做一次真实编译验证

配置完成后，用 VS Code 打开那个文件夹，按 `F12` 就能编译。

也可以双击 bat，然后粘贴文件夹路径；或者在该文件夹的终端里运行这个 bat。

> 如果希望每一步都询问，请使用 `setup.bat`，或运行 `setup-vscode-cpp.ps1 -Workspace <文件夹>`。

## 程序做了什么

按顺序执行：

1. **检查 VS Code**：搜索常见安装路径和 PATH 中的 `code` 命令；未安装时可通过 winget 安装
2. **检查 C/C++ 扩展**：`ms-vscode.cpptools`，未安装时提示安装
3. **检查 C++ 编译器**：`g++` / `clang++` / MSVC；一个都没有时可通过 winget 安装 MinGW-w64（WinLibs）
4. **生成工作区配置**（目标文件夹的 `.vscode`）：
   - `tasks.json`：默认生成任务，把当前文件编译成同名 exe
   - `launch.json`：F5 编译并调试（gdb / lldb-mi / MSVC）
   - `c_cpp_properties.json`：IntelliSense 配置
   - `settings.json`：仅在不存在时创建，开启自动保存
5. **写入 F12 快捷键**到 `%APPDATA%\Code\User\keybindings.json`（Insiders 写到对应目录）：
   ```json
   {
       "key": "f12",
       "command": "workbench.action.tasks.build",
       "when": "editorTextFocus && resourceExtname =~ /\\.(cpp|cc|cxx)$/"
   }
   ```
   仅在 `.cpp/.cc/.cxx` 文件中生效；其他文件中 F12 仍是“转到定义”。
6. **编译验证**：在临时目录生成一个 hello 程序，用检测到的编译器实际编译并运行，验证环境可用。

## 参数

| 参数 | 说明 |
| --- | --- |
| `-Workspace <路径>` | 要配置的文件夹，默认是脚本所在文件夹 |
| `-Yes` | 全部自动确认（会实际安装软件、写配置），适合批量部署 |
| `-CheckOnly` | 只检查并输出报告，不安装、不写入任何文件 |

示例：

```powershell
# 检查当前电脑的环境（只读）
powershell -NoProfile -ExecutionPolicy Bypass -File .\setup-vscode-cpp.ps1 -CheckOnly

# 配置指定文件夹
powershell -NoProfile -ExecutionPolicy Bypass -File .\setup-vscode-cpp.ps1 -Workspace D:\code\demo

# 全自动（注意：会实际安装缺失的软件）
powershell -NoProfile -ExecutionPolicy Bypass -File .\setup-vscode-cpp.ps1 -Yes
```

`setup.bat` 支持透传参数，例如：

```bat
setup.bat -CheckOnly
setup.bat -Workspace D:\code\demo
```

## F12 的行为与恢复

- 必须先打开**整个文件夹**，`tasks.json` 才会生效
- 按 F12 编译的是**已保存的**当前文件（`main.cpp` → `main.exe`）。脚本会尝试创建 `settings.json` 开启自动保存；如果工作区已有 `settings.json`，请自行开启 `files.autoSave`
- 默认任务只编译当前文件，适合单文件练习；多文件工程需要自行修改 `tasks.json` 的 `args`（或改用 CMake / Makefile）
- F12 原本的“转到定义”在 C++ 源文件中会被覆盖。可以用 `Ctrl+Click` 代替；也可以删除 `keybindings.json` 中 `"key": "f12"` 的那一段，或还原脚本生成的 `.bak-时间戳` 备份
- 修改快捷键后如果未生效，在命令面板执行 `Developer: Reload Window`
- 等效命令：`Ctrl+Shift+B`（Tasks: Run Build Task）
- 编译错误会显示在 VS Code 的终端/问题面板中

## 支持的编译器检测位置

按优先级自动检测：

- **MinGW-w64 `g++`**：PATH、MSYS2（`C:\msys64\mingw64` / `ucrt64` / `clang64` / `mingw32`）、MinGW、WinLibs、Dev-C++、RedPanda Dev-C++、Code::Blocks、TDM-GCC、w64devkit、Scoop、Qt Tools 等常见位置
- **`clang++`**：PATH、LLVM、MSYS2 clang64、Scoop
- **MSVC**：通过 Visual Studio Installer 的 `vswhere.exe` 检测，生成调用 `vcvars64.bat` 的包装脚本

调试器：优先使用同目录或常见目录的 `gdb.exe`；clang 可回退到 `lldb-mi.exe`；MSVC 使用 `cppvsdbg`。找不到调试器时仍然会配置 F12 编译，只是不生成 `launch.json`。

## 安全与可恢复性

- 覆盖 `.vscode/tasks.json`、`launch.json`、`c_cpp_properties.json`、`build-msvc.cmd` 前会生成 `.bak-时间戳` 备份
- 修改 `keybindings.json` 前也会备份；如果检测到 F12 已被其他命令占用，会跳过而不是覆盖
- 只修改**当前用户**的 PATH，不需要管理员权限；winget 安装软件时可能弹出 UAC
- 不使用 `-Yes` 时，每一步安装/修改都会询问
- `-CheckOnly` 完全不写文件，适合先看看会做什么

## 常见问题

**F12 没反应？**

- 确认是用 VS Code 打开了整个文件夹
- 确认当前文件是 `.cpp/.cc/.cxx`
- 命令面板执行 `Developer: Reload Window` 后重试
- 先按 `Ctrl+Shift+B`，看默认生成任务能否运行

**找不到编译器？**

- 重新运行脚本；新装的编译器/VS Code 可能需要重开终端或重新加载 VS Code
- 手动安装 MinGW：`winget install -e --id BrechtSanders.WinLibs.POSIX.UCRT`
- 或安装 MSYS2：`winget install -e --id MSYS2.MSYS2`，然后在 MSYS2 终端执行 `pacman -S --needed mingw-w64-ucrt-x86_64-gcc`

**winget 不可用？**

- 手动安装 VS Code：<https://code.visualstudio.com/Download>
- 手动安装 MinGW-w64（MSYS2 / WinLibs / Dev-C++ 均可），确保 `g++.exe` 在 PATH 或上述常见目录中

**F5 无法调试？**

- 需要 `gdb`（MinGW）或 `lldb-mi`。有些精简编译器包不带调试器；安装 MSYS2 的 `mingw-w64-ucrt-x86_64-gcc` 和 `gdb` 后重新运行脚本
- 仍然可以按 F12 生成 exe，然后在终端手动运行

**中文/空格路径？**

- 配置按 UTF-8 写入，VS Code 和 MinGW 通常能处理；如果编译器报奇怪的路径错误，可先把工程放到纯英文、无空格路径下验证

**双击 setup.bat 窗口一闪而过？**

- 正常情况下脚本结束前会 `pause`。如果被杀毒软件拦截 PowerShell，请改用终端手动运行 `.ps1` 的方式，并允许执行

## 文件说明

| 文件 | 作用 |
| --- | --- |
| `setup-vscode-cpp.ps1` | 主程序（可加参数、可复用） |
| `setup.bat` | 双击启动器，配置脚本所在文件夹（逐项询问） |
| `一键配置文件夹.bat` | 把任意文件夹拖上去，自动配置该文件夹（自动确认） |
| `README.md` | 本文档 |
