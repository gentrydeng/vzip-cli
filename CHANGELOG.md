# 更新日志 / Changelog

## v0.2.0

尚未发布。
Unreleased.

- 新增 VSZd 识别、列出、测试及解压；CLI 用 --base 显式提供旧块，7-Zip 插件读取同目录的完整帧文件名.base。
  Add VSZd recognition, listing, testing and extraction; CLI accepts an explicit --base, and the 7-Zip plugin reads complete-frame-filename.base beside the frame.

- 校验输出大小和 CRC32，限制旧块内存，测试缺失／错误旧块、取消与读写失败；公开夹具全部自制，游戏样本不分发。
  Validate output length and CRC32, bound source-block memory, and test missing/wrong sources, cancellation and I/O failures; public fixtures are synthetic and no game samples are redistributed.

- VZd、创建和修改功能仍未实现；Windows 10／11 与三架构目标保持不变。
  VZd, archive creation and updates remain unimplemented; Windows 10/11 and all three architecture targets are unchanged.

- 修复插件在格式探测失败后干扰 7-Zip 打开自解压包的问题，并修复宿主测试在 PowerShell 5.1 下处理预期错误输出的兼容性。
  Fix the plugin interfering with 7-Zip opening self-extracting archives after a rejected format probe, and fix expected-error handling in host tests under PowerShell 5.1.

## v0.1.0

初始发布。
Initial release.

- 识别、列出、测试和解压 VZip（VZa）及 VZstd（VSZa）；暂不支持 VZd 或创建／修改压缩包。
  Recognize, list, test and extract VZip (VZa) and VZstd (VSZa); VZd and archive creation/update are not supported.

- 提供独立 vzip.exe CLI 和 7-Zip Formats 插件，分别打包 Windows x64、x86、ARM64，面向 Windows 10／11。
  Provide a standalone vzip.exe CLI and a 7-Zip Formats plugin, packaged separately for Windows x64, x86 and ARM64, targeting Windows 10/11.

- 验证帧边界、解压大小和 CRC-32；采用 LZMA SDK 和 Zstandard 解码，原创代码以 MIT 许可发布。
  Validate framing, decoded size and CRC-32; decode with the LZMA SDK and Zstandard, with original code under the MIT license.

- 通过 GitHub Actions 构建、测试并生成制品证明；发布流程复用构建所得 ZIP，提供一份 SHA256SUMS。
  Build, test and attest artifacts with GitHub Actions; the release workflow reuses built ZIPs and provides one SHA256SUMS file.
