<p align="center">
  <img src="docs/assets/icon.png" width="88" height="88" alt="">
</p>
<h1 align="center">ClipDeck</h1>
<p align="center">在 Mac 上搜索复制过的文字、链接、颜色和图片，把常用内容放进固定板。</p>
<p align="center"><a href="README.en.md">English</a> · <a href="#快速开始">快速开始</a> · <a href="docs/guide.md">使用指南</a></p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/history-zh-dark.png">
    <img src="docs/assets/history-zh.png" width="960" alt="ClipDeck 历史面板中的备忘、固定链接、色值、图片和代码片段">
  </picture>
</p>

## 快速开始

**ClipDeck 1.8.2** 面向 Apple 芯片 Mac，最低系统为 macOS 14。从源码构建请使用带 macOS 27.3 或更新 SDK 的 Xcode。

```sh
git clone https://github.com/FivespeedDoc/ClipDeck.git
cd ClipDeck
./build.sh
open dist/ClipDeck.app
```

首次打开时点击「开启剪贴板历史」，按系统提示允许 ClipDeck 从其他应用粘贴。复制一段新文字，按 **⇧⌘V** 打开历史，直接输入关键词搜索。按 **回车** 复制选中项，再用 **⌘V** 粘贴。

| 面板快捷键 | 操作 |
| --- | --- |
| 空格 | 预览选中项 |
| ⇧↩ | 复制为纯文本 |
| ⌘P | 固定或取消固定 |
| ⌘T | 暂停或恢复记录 |

## 历史保存在哪里

默认仅保存在内存中。锁屏、睡眠或退出应用时，所有记录都会清空，包括已固定项。要跨会话保留历史，可在「设置 → 隐私与存储」开启本地加密保存，并选择是否使用钥匙串解锁。也可选择明文保存，此时任何能读取历史文件的人或应用都能看到内容。

构建脚本使用本机临时签名。运行 `./test.sh --languages` 可测试简体中文、繁体中文和英文界面。
