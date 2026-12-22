# Aidoku2 使用说明

基于 Aidoku 0.9.1 修改，应用标识为 `app.aidoku.Aidoku2`。桌面显示 Aidoku2，工程和图标沿用原版。原版书架、文件和阅读进度不会自动迁移。

## 用 GitHub Desktop 构建

1. 新建空仓库 Aidoku2，建议设为私有。用 GitHub Desktop 打开仓库目录。
2. 将解压后的项目内容复制到仓库根目录。确认 .github、Aidoku、Aidoku.xcodeproj、Checks 这四个文件夹并排放置。保留仓库原有的 .git。
3. Commit 后 Publish repository 或 Push origin。GitHub 网页进入 Actions，打开 Build Aidoku2 IPA。每次推送自动运行，也可点 Run workflow。私有仓库的 macOS 构建会使用 Actions 额度。
4. 成功后，在该次运行页面下方的 Artifacts 下载 Aidoku2-IPA，解压得到 Aidoku2.ipa。将 IPA 传到 iPad，用 TrollStore 打开。若提示覆盖原版，先取消并核对应用标识。

上游代码使用 iOS 27 SDK 接口。工作流会在 macos-latest 中寻找 Xcode 27，若第一步列出的版本没有 27，需要换用预装 Xcode 27 的 macOS 运行器。构建产物未签名，不能直接通过系统“文件”安装。工程主目标最低 iOS 15，实际兼容性和 TrollStore 安装需真机验证。侧载版本的 iCloud 等服务可能不可用。

## 放入漫画

先在 Aidoku2 的浏览页添加并打开“本地文件”，让应用建立 Local 目录。在 iPad 的“文件”中进入“我的 iPad” → Aidoku2 → Local。复制整本漫画文件夹进去。例如下面三个文件属于同一本漫画。

- Local/漫画名/cover.jpg
- Local/漫画名/单章节/001.jpg
- Local/漫画名/单章节/002.webp

多话漫画把“单章节”换成“第01话”“第02话”等多个同级文件夹。每话只读该层图片，忽略隐藏文件、空目录、非图片和更深层目录。支持 JPG、JPEG、PNG、WebP 等原版图片扩展名，具体解码能力取决于原版阅读器和系统。ZIP、CBZ 仍可使用原来的导入按钮。文件夹直接放入 Local 即可。

复制完成后退出再进入“本地文件”刷新。首次建议用副本测试封面、页序、重开后的进度和新增章节。扫描不会移动、改名或压缩图片。原版的本地删除功能仍可能删除磁盘上的整个章节或漫画目录，请保留备份。重命名章节可能被视为新章节。
