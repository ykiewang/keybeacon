# Tasks: 007-layout-library

**Input**: Design documents from `/specs/007-layout-library/`

**Prerequisites**: spec.md ✅, research.md ✅, data-model.md ✅, plan.md ✅

## Phase 1: 库核心（阻塞所有后续）

**Purpose**: `LayoutLibrary` 查询逻辑 + Totem 坐标数据 + 线性检测算法

- [ ] T001 在 `BleWidgetCore/LayoutLibrary.swift` 中定义 `LayoutEntry`、`LayoutSource`、`LayoutLibrary`（`isLinearFallback`、`lookup(deviceName:keyCount:)`）
- [ ] T002 在 `BleWidgetCore/LayoutLibraryData.swift` 中手写 Totem 38 键条目（坐标来自 `iamavolk/totem-shield-module` → `totem-layout.dtsi`，与 `KeymapGoldenSampleTests.totemKeys` 对齐）
- [ ] T003 [P] 在 `BleWidgetCoreTests/LayoutLibraryTests.swift` 中覆盖：`isLinearFallback` 真/假样本、`lookup` 命中/键数不符/名字不符、Totem 坐标 count==38

**Checkpoint**: T001~T003 完成后 Phase 2 可并行推进

---

## Phase 2: KeymapSnapshot 合并管线

**Purpose**: 在 snapshot 解析后、渲染前插入布局替换逻辑

- [ ] T010 在 `KeymapModel.swift` 的 `KeymapSnapshot` 增加 `layoutSource: LayoutSource`（默认 `.firmware`，Codable 兼容——加 `default` 保证旧缓存不破坏）
- [ ] T011 在 `KeymapSnapshot` 添加 `func applyingLibraryLayout(deviceName: String) -> KeymapSnapshot`：检测线性回退 → 查库 → 替换 `keys`，更新 `layoutSource`，`bindings` 不变
- [ ] T012 [P] 为 `applyingLibraryLayout` 添加测试：线性输入 + 设备名 `"TOTEM"` → keys 变为库坐标，layoutSource == `.library`；非线性输入 → 不替换；名字不符 → `.linearUnknown`

**Checkpoint**: T010~T012 完成后 Phase 3 可推进

---

## Phase 3: AppDelegate 接入 + UI 提示

**Purpose**: 在 fetch 成功回调中调用合并，KeymapPanel 显示布局来源

- [ ] T020 在 `AppDelegate.showKeymapPanel()` 的 fetch 成功回调中，对 `snapshot` 调用 `applyingLibraryLayout(deviceName: activeKeyboard?.displayName ?? "")`，再传给 `keymapPanel.update(snapshot:)`
- [ ] T021 在 `KeymapPanel` 标题区（或副标题 label）根据 `snapshot.layoutSource` 显示提示：`.library(let e)` → `"布局: 库 / \(e.displayName)"`；`.linearUnknown` → `"未知键盘 — 线性布局"`；`.firmware` → 不显示额外文字
- [ ] T022 新增 L10n 条目：`Keymap_SourceLibrary`（EN: `"Layout: library (%@)"`，中: `"布局：库 / %@"`）和 `Keymap_SourceUnknown`（EN: `"Unknown keyboard — linear layout"`，中: `"未知键盘 — 线性布局"`）

---

## Phase 4: 工具脚本（DTSI → Swift）

**Purpose**: 离线自动化生成 LayoutLibraryData.swift，降低未来新增板子的成本

- [ ] T030 创建 `tools/dtsi/`，放入 `totem-layout.dtsi`、`corne.dtsi`、`lily58.dtsi`（从 GitHub 拉取，注明来源 URL 和 commit）
- [ ] T031 编写 `tools/extract_layouts.py`：解析 `key_physical_attrs w h x y r rx ry` → 输出 `LayoutLibraryData.swift` 字面量；README 注明使用方式
- [ ] T032 用脚本生成 Corne-42 和 Lily58-58 条目，追加到 `LayoutLibraryData.swift`，补测试

---

## Phase 5: 实机验证

- [ ] T040 连接 Totem（原厂 `zmk-config-totem`，无 physical layout），打开键位图，确认渲染出弓形分体几何，标题区显示 `"布局: 库 / Totem (38 keys)"`
- [ ] T041 确认固件已有真实 physical layout 的设备（如 `ykiewang/zmk-config-totem`），打开键位图，确认走 `.firmware` 路径，标题区无额外提示

---

## Dependencies & Execution Order

```
Phase 1（T001~T003）→ Phase 2（T010~T012）→ Phase 3（T020~T022）→ Phase 5
                                           ↘
                                            Phase 4（T030~T032，可与 Phase 3 并行）
```

- T002 坐标必须与 `KeymapGoldenSampleTests.totemKeys` 一致（同一来源）
- T010 的 Codable `default` 是保证现有 186 个测试不破坏的关键
- Phase 4 是降成本工具，不阻塞发布
