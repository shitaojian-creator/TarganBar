# Contributing to TarganBar

感谢有兴趣参与 **TarganBar** 的开发与改进。

## 本地开发环境

- macOS 14.0+
- Xcode 15+ / Swift 5.9+

```bash
git clone https://github.com/shitaojian-creator/TarganBar.git
cd TarganBar
swift test
./scripts/build_app.sh
```

## 提交流程

1. Fork 本仓库并从 `main` 拉出功能分支。
2. 保持纯 Swift / AppKit / SwiftUI 原生实现，避免引入重型第三方运行时或非 MIT/BSD/Apache 兼容许可代码。
3. 提交前确保 `swift test` 与 `swift build -c release` 全部通过。
4. 创建 Pull Request，简明说明改动动机与验证方式。
