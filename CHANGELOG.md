# Changelog

King 的版本变更记录。新改动写在 `## [Unreleased]` 下；执行 `scripts/release.sh` 时会自动归入新版本，
并作为 GitHub Release 正文和 App 内更新弹窗的说明。

分类用：`### 新增`、`### 改进`、`### 修复`、`### 移除`。

## [Unreleased]

## [1.1.0] - 2026-12-17

### 新增

- 自动更新：启动时及每 24 小时检查新版本，可在菜单「King → 检查更新…」或「设置 → 关于」中手动检查；支持开启「自动下载并在退出时安装」。
- 安装包同时支持 Apple Silicon（arm64）与 Intel（x86_64）。
