# TarganBar

原生 macOS 顶部刘海效率工具与轻量鼠标平滑增强器，基于 Swift / AppKit / SwiftUI 构建，面向 Apple Silicon 与 macOS 14+。

## 核心功能

- **物理刘海融合与收起态实时活动**：适配带刘海 MacBook 与外接显示器（支持超薄隐形或仿真刘海），收起时零干扰，支持媒体封面声波、相机/麦克风隐私点、蓝牙电量及电源插拔提示。
- **主岛媒体控制与音量胶囊**：专辑封面背景光晕、进度拖拽、输出设备直达，右上角喇叭按钮点击弹出紧凑音量调节条，失焦自动收起。
- **隔空传送与局域网快传**：拖入顶部即可暂存文件，支持原生 AirDrop 投送、拖出复用及按需开启局域网扫码下载（关闭即释放端口）。
- **粘贴板历史**：自动收录文本、链接、代码与图片缩略图，`⇧⌘V` 唤起并自动聚焦搜索，回车直接粘贴首条命中内容。
- **系统与软件实时监控**：基于 Darwin `libproc` 与 Mach/IOKit 原生采样，无子进程开销，支持按内存 MB 与 CPU% 查看软件占用并一键退出。
- **内置快捷终端**：`⌃\`` 唤起懒加载原生 zsh 终端，关闭或释放会话后零残留。
- **Windows 鼠标滚轮与侧键映射**：外接鼠标滚轮方向还原与 120Hz 平滑阻尼滚动（触控板与远程桌面/游戏自动直通），支持自定义多组侧键快捷键。

## 系统要求

- macOS 14.0+
- Xcode 15+ / Swift 5.9+

## 构建与运行

```bash
# 运行单元测试
swift test

# 编译 Release 版本并打包签名安装至 /Applications/TarganBar.app
./scripts/build_app.sh
```

## 开源许可

本项目采用 [MIT License](LICENSE) 开源。

第三方开源组件许可声明：
- [SwiftTerm](Vendor/SwiftTerm/LICENSE) — MIT License
- [NotchKit](Vendor/NotchKit/LICENSE) — MIT License
