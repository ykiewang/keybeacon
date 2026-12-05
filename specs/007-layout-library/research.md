# Research: 007-layout-library

## 一、问题根因

固件走 `zmk,physical-layout` 节点回退的条件（`app/src/physical_layouts.c`）：

1. DT 中无任何 `zmk,physical-layout` 兼容节点 → ZMK 合成"默认布局"，`keys_len = 0`
2. `build_keymap_data()` 在 `keys_len == 0` 时退到线性填充：`x = i * 100, y = 0, r/rx/ry = 0, w = h = 10`

app 侧 `KeymapSnapshot` 拿到的 `KeyEntry` 全部满足：

```
y == 0 && r == 0 && rx == 0 && ry == 0 && x == index * 100
```

这个模式**在 app 侧完全可识别，不需要固件配合**。

## 二、GitHub 调研结论（120 个 zmk-config 抽样）

| 类别 | 比例 |
|------|------|
| 有带坐标 physical layout | ~31% |
| 有 dtsi 但走 matrix-transform | ~32% |
| 无 dtsi（依赖上游 shield 模块） | ~39% |

关键发现：
- **Totem 原厂** `GEIGEIGEIST/zmk-config-totem` 只有 `zmk,matrix-transform`，无 physical layout，走线性回退。
- 实际带坐标的 layout 多数来自**上游 ZMK shield 模块**（如 `iamavolk/totem-shield-module`、ZMK 主仓 `app/boards/shields/`），不在用户 config 仓库里。
- Corne 等常用板的 layout 在 ZMK 主仓 `app/boards/shields/corne/` 有 `.dtsi`。

## 三、数据来源（DTSI 文件定位）

| 键盘 | 文件位置 | 键数 | 备注 |
|------|----------|------|------|
| Totem | `iamavolk/totem-shield-module` → `totem-layout.dtsi` 或 `BildermanKawasaki/zmk-keyboard-totem` → `boards/shields/totem/totem-layout.dtsi` | 38 | 有旋转拇指键 |
| Corne (CRKBD) | `zmkfirmware/zmk` → `app/boards/shields/corne/corne.dtsi` 或 `corne-layout.dtsi` | 42 / 36 | 视 `corne_left`+`corne_right` 组合 |
| Lily58 | `zmkfirmware/zmk` → `app/boards/shields/lily58/lily58.dtsi` | 58 | |
| Sofle | `zmkfirmware/zmk` → `app/boards/shields/sofle/sofle.dtsi` | 58 | |
| Kyria | `zmkfirmware/zmk` → `app/boards/shields/kyria/kyria.dtsi` | 50 | |
| Glove80 | `moergo-sc/glove80-zmk-config` | 80 | 一体式 |

## 四、解析方案

DTSI 物理布局节点结构：

```dts
default_layout: ... {
    compatible = "zmk,physical-layout";
    display-name = "Default";
    keys = <&key_physical_attrs w h x y r rx ry
            &key_physical_attrs ...>;
};
```

- 参数单位：`w`/`h` 单位 0.1u（uint8），`x`/`y` 单位 0.01u（int16），`r`/`rx`/`ry` 单位 0.01°（int16）
- 与 KBP wire 格式 `key_entry` 12B 一一对应，可直接生成 `KeyEntry` 数组

Python 脚本（离线，不进 app bundle）解析后输出 Swift 源码，作为 `LayoutLibrary.swift` 编译进 `BleWidgetCore`。

## 五、线性布局检测算法

```swift
func isLinearFallback(_ keys: [KeyEntry]) -> Bool {
    guard keys.count > 1 else { return false }
    return keys.enumerated().allSatisfy { i, k in
        k.y == 0 && k.r == 0 && k.rx == 0 && k.ry == 0
        && k.x == Int16(i * 100)
    }
}
```

误判风险：极少数一行键盘（如 `macropad` 一行10键）也会满足此条件 → 通过设备名匹配双重校验降低误判概率。

## 六、设备名匹配策略

BLE 设备名来自 ZMK `CONFIG_BT_DEVICE_NAME`，通常为 `"TOTEM"`、`"Corne"`、`"Lily58"`，全大写或首字母大写。

匹配规则：`deviceName.lowercased().contains(keyword)` + `keyCount == expected`，两个条件都满足才替换。

优先级：精确键数 > 名称子串；多条匹配取第一条（按添加顺序）。

## 七、不做的事

- 不解析 `zmk,matrix-transform`（行列映射，非几何坐标）
- 不运行时网络拉取
- 不支持用户自定义导入（本 feature 范围外）
- Windows 客户端本期不实现
