# 油量升数 DID —— cargeek / OBDb 大众库发现（2026-12-20）

## 来源与可靠性

- 数据源：`https://cargeek.org/vehicles/volkswagen/passat/pids?category=fuel&set=Volkswagen-Passat`
- OBDb 会标记每个 DID 是否被真车应答过（"Answered by a car"），比 Car Scanner 的私有配置更透明。

## 车型配置必须选混动版（关键）

- **Car Scanner 选配置时务必选 `Volkswagen MQB: Passat B8 GTE Hybrid`（混动）**，不要选燃油版 Passat B8。
  - 原因：混动版油箱容积 **50L**，燃油版 **66L**，口径不同。用户锚点 `45.29L + 自由空间 5L ≈ 50L` 正是混动版口径；若按燃油版 66L 算，油量百分比会系统性偏低。
- **cargeek/OBDb 库没有单独的 GTE Hybrid 配置集**，只有 `Volkswagen-CC` 和 `Volkswagen-Passat` 两个集；但 `Volkswagen-Passat` 集已包含混动专属模块与 DID：
  - Battery Energy Control Module（BEM）`7E5→7ED`，DID `028C` = HV 电池 SOC，公式 `x × 100 ÷ 255 %`——与 APP 现有 SOC 读取代码完全一致，证明混动数据没漏。
  - 因此本库可安全用于本车混动 DID 查询，前提是查 `set=Volkswagen-Passat`。
- 关键验证：Car Scanner 显示 `燃油位输入 (%) = 90.59%`。用库里 DID `F42F` 的官方公式 `x × 20 ÷ 51 %` 反推：
  `90.59 ÷ (20/51) = 231 = 0xE7`，`231 × 20/51 = 90.59%` —— **精确吻合**。
  证明 Car Scanner 的油量百分比就是这个 DID，官方公式，无需单点凑系数。

## 候选 DID（按可信度排序）

| DID | 模块 | CAN 请求→响应 | 官方公式 | 单位 | 真车应答 |
|---|---|---|---|---|---|
| `F42F` | ECM | 7E0→7E8 | `x × 20 ÷ 51` | % | ✅ every year |
| `2206` | 仪表 | 714→77E | `x` | L | ✅（2011/2013/2014/2016/2019 未应答，其余应答） |
| `2206` | ECM | 7E0→7E8 | `x` | L | ✅（2014 on，部分年份未应答） |
| `100C` | ECM | 7E0→7E8 | `x ÷ 100` | L | ✅ every year（Fuel level variant） |
| `14B4` | ECM | 7E0→7E8 | `x ÷ 100` | L | ✅ every year（Fuel level input, v1） |
| `24FC` | ECM | 7E0→7E8 | `x × 1000 ÷ 10000` (=x/10) | L | ❌ 未应答 |

## 45.29L 的反推 raw（实车跑一次即可确认哪个命中）

| DID | 期望 raw | 十六进制 |
|---|---|---|
| `2206` (x L) | 45 (0x2D) | `62 22 06 2D` |
| `100C` (x/100 L) | 4529 | `62 10 0C 11 B1` |
| `14B4` (x/100 L) | 4529 | `62 14 B4 11 B1` |
| `24FC` (x/10 L) | 453 | `62 24 FC 01 C5` |
| `F42F` (%) | 231 | `62 F4 2F E7` |

## 落地步骤

1. 上车（READY 状态），跑 `tools/fuel_probe.py`：
   `python tools/fuel_probe.py --address 41:42:86:9B:88:BF`
2. 看哪个 DID 返回的 raw 落在上表附近（且和 Car Scanner 当前油量一致）。
3. 把命中的 DID 加进 `VendorTelemetryService`：加一个 `readFuelLiters` 读真实升数，
   油量% = 升数 ÷ 50（油箱标称容积），彻底替掉 `raw×90.58/563` 的油表刻度近似。
4. `F42F` 是保底：它直接给百分比，公式官方，命中即可用，比升数更省事。

## 备注

- 之前定表说 `012F`（标准 OBD 燃油 PID）不支持，是因为 PID 位图里没有；但厂商私有 DID（`F42F`/`2206` 等）走 UDS，不受此限制——这正是 Car Scanner 能读而我们读不到的原因。
- 数据库还有大量其它信号（机油温度、DPF、12V 电池等），后续可按需查阅：
  `https://cargeek.org/vehicles/volkswagen/passat/pids?set=Volkswagen-Passat&category=<分类>`
