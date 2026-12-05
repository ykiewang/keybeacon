# Plan: 007-layout-library

## 技术决策

| 决策点 | 选择 | 理由 |
|--------|------|------|
| 数据获取 | 离线脚本生成 Swift 源码，编译进 bundle | 零网络依赖、零运行时解析风险、可版本化 diff |
| 库形式 | `BleWidgetCore` 内静态数据结构 | macOS/Windows 共用 core 逻辑（Windows 后续可复用数据源） |
| 匹配键 | BLE 设备名关键词（lowercase contains） + keyCount 精确 | 双重校验降低误判；设备名是 ZMK `CONFIG_BT_DEVICE_NAME`，命名高度规约 |
| 触发时机 | `KeymapSnapshot` 解析后、渲染前 | 不改 BLE 拉取路径，只在 display pipeline 插入一步 |
| 固件信号 | 仅靠 app 侧线性模式检测，不改固件协议 | 免 KBP 版本升级；KBP 1.4 无需 bump |

## 实现架构

```
BLE 拉取 (现有 KeymapDataFetcher)
    ↓
KeymapSnapshot (keys 为线性回退模式?)
    ↓ 是
LayoutLibrary.lookup(deviceName, keyCount)
    ↓ 命中
KeymapSnapshot.keys ← entry.keys
layoutSource = .library(entry)
    ↓ 未命中
layoutSource = .linearUnknown（UI 显示提示）
```

插入点在 `KeymapPanel.update(snapshot:)` 之前，由
`AppDelegate.showKeymapPanel()` 的 fetch 回调中调用
`snapshot.applyingLibraryLayout(deviceName:)`。

## 组件与文件

### 新增

| 文件 | 内容 |
|------|------|
| `BleWidgetCore/LayoutLibrary.swift` | `LayoutEntry`、`LayoutLibrary`、`isLinearFallback`、`lookup` 纯逻辑 |
| `BleWidgetCore/LayoutLibraryData.swift` | 脚本生成的所有 entry 字面量（手写初版 Totem，后续脚本化） |
| `tools/extract_layouts.py` | DTSI → Swift 转换脚本 |
| `BleWidgetCoreTests/LayoutLibraryTests.swift` | 线性检测 + 查库 + 合并逻辑测试 |

### 修改

| 文件 | 变更 |
|------|------|
| `BleWidgetCore/KeymapModel.swift` | `KeymapSnapshot` 增 `layoutSource`；新增 `applyingLibraryLayout(deviceName:)` |
| `BleWidget/KeymapPanel.swift` | 标题区显示布局来源（"布局: 库/Totem" 或 "未知键盘—线性"） |
| `BleWidget/AppDelegate.swift` | fetch 成功回调中插入合并调用 |

## 关键风险与对策

1. **误替换**：真实布局恰好满足线性模式 → 只有单行 macropad 可能；库条目要求 keyCount 精确匹配，macropad 键数（≤16）不在库中，风险可忽略。
2. **键数对应错位**：库坐标按 ZMK position 顺序排列，若用户 keymap 的 position 顺序不同（自定义 matrix transform），渲染会错位 → 文档说明此限制；匹配仅替换几何，不改 bindings。
3. **DTSI 坐标单位**：`w/h` 是 0.1u、`x/y` 0.01u，脚本必须按 KBP `key_entry` 的比例转换（固件已做 12B 打包，脚本对齐同一比例）。
4. **库膨胀**：只收 3~5 款常见键盘，不做全量镜像。

## 测试策略

- 单元测试：`isLinearFallback`（真/假线性样本）、`lookup`（命中/键数不符/名字不符）、`applyingLibraryLayout`（替换后 keys == 库坐标，bindings 不变，layoutSource 正确）
- Golden：Totem 38 键线性 payload → 合并后 == 库中 totem-38 坐标
- 回归：现有 186 个测试不破坏（`KeymapSnapshot` 新增字段有默认值，Codable 兼容）

## 发布节奏

1. Phase 1（库+测试）→ 2. Phase 2（合并管线+UI 提示）→ 3. Phase 3（脚本化 DTSI 生成）→ 4. 实机 Totem 验证
