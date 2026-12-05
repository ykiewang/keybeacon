# Data Model: 007-layout-library

## 一、核心类型

### `LayoutEntry`

库中一条记录，代表一款键盘的物理布局。

```swift
public struct LayoutEntry {
    public let id: String           // 唯一标识，如 "totem-38"
    public let displayName: String  // 人类可读名，如 "Totem (38 keys)"
    public let keywords: [String]   // BLE 设备名匹配关键词（lowercase），如 ["totem"]
    public let keyCount: Int        // 期望键数，作为二次校验
    public let keys: [KeyEntry]     // 物理坐标数组（与 KBP wire format 一致）
}
```

`keys` 数组的元素类型复用 `BleWidgetCore` 中已有的 `KeyEntry`（12 字节线上格式对应的 Swift 结构）：

```swift
public struct KeyEntry: Equatable, Codable {
    public let x: Int16    // 0.01u
    public let y: Int16    // 0.01u
    public let w: UInt8    // 0.1u
    public let h: UInt8    // 0.1u
    public let r: Int16    // 0.01°
    public let rx: Int16   // 0.01°（旋转锚点 x）
    public let ry: Int16   // 0.01°（旋转锚点 y）
}
```

### `LayoutLibrary`

静态单例，持有所有已知布局的查询接口。

```swift
public struct LayoutLibrary {
    public static let shared = LayoutLibrary()
    private let entries: [LayoutEntry]

    /// 按 BLE 设备名 + 键数查库。
    /// 返回第一条匹配（keywords 子串 AND keyCount 精确相等）。
    public func lookup(deviceName: String, keyCount: Int) -> LayoutEntry?

    /// 判断一组 KeyEntry 是否为固件线性回退。
    public static func isLinearFallback(_ keys: [KeyEntry]) -> Bool
}
```

### `LayoutOverride`

app 侧合并点，表示"用库坐标替换固件坐标后的快照"。

```swift
public enum LayoutSource {
    case firmware           // 固件提供了真实坐标，直接用
    case library(LayoutEntry)  // 检测到线性回退，用库条目替换
    case linearUnknown      // 线性回退但库中无匹配
}
```

`KeymapSnapshot` 新增：

```swift
public var layoutSource: LayoutSource
```

---

## 二、线性回退检测

判定条件（全部满足才为线性回退）：

```
keys.count >= 2
∀ i: keys[i].y == 0
        && keys[i].r == 0
        && keys[i].rx == 0
        && keys[i].ry == 0
        && keys[i].x == Int16(i * 100)
```

这是固件 `build_keymap_data()` 在 `keys_len == 0` 时写入的精确模式。

---

## 三、坐标来源（DTSI → Swift）

Python 脚本 `tools/extract_layouts.py` 离线解析 DTSI：

```
key_physical_attrs w h x y r rx ry
         ↓ 单位已是 0.1u/0.01u/0.01°，直接对应 KeyEntry 字段
```

脚本输出 `BleWidgetCore/LayoutLibraryData.swift`，其中包含
所有已知 `LayoutEntry` 的字面量初始化，编译时固化。

---

## 四、初始库条目（v1，可增量扩充）

| id | displayName | keywords | keyCount | 坐标来源 |
|----|-------------|----------|----------|----------|
| `totem-38` | Totem (38 keys) | `["totem"]` | 38 | `iamavolk/totem-shield-module` → `totem-layout.dtsi` |
| `corne-42` | Corne / CRKBD (42 keys) | `["corne", "crkbd"]` | 42 | `zmkfirmware/zmk` → `app/boards/shields/corne/` |
| `lily58-58` | Lily58 (58 keys) | `["lily58"]` | 58 | `zmkfirmware/zmk` → `app/boards/shields/lily58/` |

---

## 五、文件组织

```
app/macos/Sources/BleWidgetCore/
  LayoutLibrary.swift          ← 查询逻辑 + 检测算法（手写）
  LayoutLibraryData.swift      ← 所有 LayoutEntry 字面量（脚本生成）

tools/
  extract_layouts.py           ← 离线 DTSI 解析脚本
  dtsi/
    totem-layout.dtsi
    corne.dtsi
    lily58.dtsi
```
