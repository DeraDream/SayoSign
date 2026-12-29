# 签名权限与身份兼容

## 主应用权限

最终应用级权限来自原签名，再由用户导入的额外权限覆盖。描述文件用于授权，不作为所有能力的默认请求清单。应用身份、团队、钥匙串和调试授权按新签名身份处理；App Groups 继续使用原有选择和授权机制。

原签名支持 XML 和受支持的 DER 权限编码。通用二进制各架构权限必须一致；XML/DER 同时存在时也必须一致。无法解析时停止并报告，不把损坏输入当作未签名应用。无权限数据时可以继续，但需额外提供应用需要的能力配置。

Associated Domains 仅接受 `service:domain` 字符串数组，例如：

```xml
<key>com.apple.developer.associated-domains</key>
<array>
    <string>applinks:go.yforward7.top</string>
</array>
```

额外权限中的空数组表示清空。没有请求时省略此项；描述文件中的字符串 `*` 只参与授权，不写成最终域名配置。域名类型、语法及描述文件授权都会检查；网站端 AASA 等配置仍需开发者另行保证。未授权或无法判断授权的请求会报错，不静默删除。

主应用的额外权限不传播给扩展。扩展继续使用各自描述文件及现有扩展签名流程；Safari 共用主应用固定身份的例外仍保留。扩展描述文件中的 Associated Domains 字符串 `*` 同样不作为实际域名请求。

## Bundle ID

未手动选择时，匹配的固定 App ID、授权原 ID 的通配符描述文件保留原 Bundle ID；不匹配的固定 App ID 默认采用描述文件的 Bundle ID。恢复的配置属于明确选择，不会被默认规则覆盖。

修改 ID 会影响覆盖更新、数据及关联能力。高级兼容模式可保留不同 Bundle ID，签名时不再弹窗确认，但安装可能失败，关联能力也可能不可用。Safari 共享身份另行说明。

确认发生在本次隔离工作副本、额外权限和扩展描述文件准备完毕后。每次签名重新确认，不保存或复用风险批准。

CLI 默认拒绝固定 App ID 与显式 `-b` 不匹配；在审阅报错中的最终身份对后，可使用 `-Y` 明确接受本次兼容风险。底层 API 的 `confirm_identity_mismatch` 也只用于单次调用，不得持久化为批准。

## 配置恢复

以签名前原始 Bundle ID 关联应用，不以版本、IPA 文件名或签后 ID 识别。默认自动恢复最近配置；用户仍可切换为手动恢复或不记录。已有明确的历史模式设置不变。

额外权限导入后复制到持久资源目录；历史同时保存内容快照并在恢复、签名时检查一致性。描述文件保存内容快照用于变化提示，引用仍随证书记录。资源缺失或内容改变会明确报错，不静默替换。新 IPA、证书或描述文件仍须重新授权校验。

签名页面菜单提供恢复默认和删除该 App 配置。旧版本已签名的记录在再次成功保存时补充内容快照。

当主程序没有原始权限声明时，签名页面可识别主应用目录下的 `SayoSign-entitlements.plist`（标准 plist 字典），或者 Expo 的 `EXConstants.bundle/app.config` 中的 `ios.associatedDomains`。前者优先；Expo 仅提取明确列出的关联域名。页面展示来源和完整权限内容，用户主动选择后才会保存为额外权限，不覆盖已导入或恢复的配置。文件仅是未经信任的请求，仍需通过签名时的描述文件授权；这些内容不会自动赋予扩展权限。读取限制为常规文件、非符号链接且不超过 1 MiB；其他格式或路径不会被猜测。

## 测试

```sh
make
python3 tests/permissions_check.py build/sayosign
python3 tests/macho_stream_check.py build/sayosign
```

测试读取最终 IPA 中的 Info.plist、签名 XML/DER，而非只检查界面。iOS 签名、Safari 扩展及配置模型回归测试另见 `app/Tests/AppGroupTests.swift`、`tests/SigningConfigurationTest.swift`，需 macOS/Xcode 环境运行。
