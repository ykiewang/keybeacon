# Feature Specification: 离线物理布局库（Layout Library）

**Feature Branch**: `feat/layout-library`

**Created**: 2026-11-28

**Status**: Draft

**Input**: 研究发现约 31% 的 zmk-config 仓库显式定义了带坐标的 physical layout，其余键盘（包括 Totem 原厂配置）走固件合成线性回退，导致键位图显示为"一字排开"。本 feature 在 app 侧内置一份离线布局表，通过 BLE 设备名 + 键数匹配，在固件不提供真实几何时自动补全。

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Totem 用户无需修改固件即可看到真实键位形状 (Priority: P1)

Totem 用户使用原厂 `zmk-config-totem`（无 `physical_layout` 节点），连接 KeyBeacon 后按快捷键打开键位图，看到真实的 38 键弓形分体布局而不是一字排开的方块。

**Why this priority**: Totem 是当前最主要的测试用例，原厂配置走线性回退，这是 007 feature 存在的直接动因。

**Independent Test**: 连接 Totem（固件无 physical layout），打开键位图，确认渲染出弓形分体几何而非线性条。

**Acceptance Scenarios**:

1. **Given** 固件回退为线性布局（所有键 `y=0, r=0, x=i*100`），**When** app 检测到此模式，**Then** 自动按设备名 + 键数查库，用库中坐标替换渲染，不影响 binding 显示。
2. **Given** 固件已提供真实 `physical_layout` 坐标（非线性），**When** 打开键位图，**Then** 直接使用固件坐标，不查库，库不干扰正常路径。
3. **Given** 设备名匹配但键数不符（如名叫 "Totem" 但只有 36 键），**When** 查库，**Then** 不替换，保持原始数据并在 UI 给出提示。

---

### User Story 2 - Corne / Lily58 等常见板自动识别 (Priority: P2)

用户连接 Corne 或 Lily58，这些键盘固件也无 physical layout 节点，app 自动匹配库中对应条目并渲染正确几何。

**Why this priority**: 验证库的通用性，但优先级低于 Totem 单板验证。

**Acceptance Scenarios**:

1. **Given** 设备名含 `"corne"` 且键数为 42，**When** 查库，**Then** 渲染 Corne 42 键的交错列布局。
2. **Given** 设备名含 `"lily58"` 且键数为 58，**When** 查库，**Then** 渲染 Lily58 分体布局。

---

### User Story 3 - 未知键盘回退优雅降级 (Priority: P2)

连接一把名字和键数都不在库中的键盘，固件走线性回退，app 检测到线性布局后无库匹配，显示线性布局并给出"未知键盘，显示线性布局"提示，不崩溃。

**Acceptance Scenarios**:

1. **Given** 设备名无匹配且固件线性回退，**When** 查库无结果，**Then** 保持线性渲染，状态栏或标题区显示 `"Unknown keyboard — showing linear layout"`。
2. **Given** 任何查库路径，**When** 库文件损坏或缺失，**Then** app 不崩溃，降级到线性显示。

---

## Non-Goals

- 不在运行时从网络拉取 DTSI 或坐标数据（离线优先，零网络依赖）。
- 不支持用户手动导入自定义布局（本 feature 范围外）。
- 不修改固件侧任何代码。
- Windows 客户端本 feature 不实现（macOS 专属，Windows 可后续跟进）。
