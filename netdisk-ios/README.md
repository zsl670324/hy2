# 虎啸网盘 iOS 版

SwiftUI 复刻：文件列表、搜索、图片页、设置（自定义服务器+密码登录）、删除、下拉刷新。

## 无 Mac 编译（GitHub Actions，推荐）
本包已带 `project.yml`（XcodeGen）和 `.github/workflows/build-ios.yml`：
1. 把本目录内容推到 GitHub 仓库（Actions 对公开仓库免费）
2. 仓库 Actions 页手动运行 “Build iOS unsigned IPA”（或推送源码自动触发）
3. 下载产物 `HuxiaoNetdisk-unsigned-ipa`，得到未签名 IPA
4. iPhone 用 SideStore / AltStore 以自己的免费 Apple ID 签名安装，7 天有效、自动续签（SideStore 无需电脑在旁）

## 有 Mac
装 XcodeGen 后 `xcodegen generate` 生成工程，Xcode 打开选 Personal Team，连 iPhone 运行，免费签名 7 天。

## 说明
- 免费 Apple ID 签名 7 天，最多同时 3 个自签 App；付费开发者账号 $99/年、1 年有效
- 未签名 IPA 不能直接安装，必须经 SideStore/AltStore 用自己的 Apple ID 签
- 源码尚未真机编译验证，首次 CI 构建如报错把日志发回即可修
