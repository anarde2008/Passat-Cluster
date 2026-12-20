"""油量升数 DID 实车探测（来自 cargeek/OBDb 大众 Passat 库）。

用途：找出本车能返回真实油量(升)或油量的 UDS DID，替换 APP 里的
油表刻度近似算法（raw × 90.58 / 563）。

用法：
  python fuel_probe.py --address 41:42:86:9B:88:BF

上车需 READY 状态。探测前请先在 Car Scanner 读一次当前油量升数，
用于和下面各 DID 的返回值对照，命中者即为真实油量口径。

【重要】Car Scanner 选配置必须选混动版：
  "Volkswagen MQB: Passat B8 GTE Hybrid"
  不要选燃油版 Passat B8 —— 混动版油箱容积 50L，燃油版 66L，口径不同。
  用户锚点 45.29L + 自由空间 5L ≈ 50L 正是混动版口径。

【cargeek 库配置集】只有 Volkswagen-CC 与 Volkswagen-Passat 两个集，
  没有单独 GTE Hybrid 集；但 Volkswagen-Passat 集已包含混动电池模块
  (BEM 7E5→7ED, DID 028C HV battery SOC)，本脚本 DID 均取自该集。
"""
import argparse
import asyncio
import datetime
import os

from bleak import BleakClient

import vgate_probe as vp

# (发送ID, 期望响应ID, DID, 名称, 官方公式, 45.29L时的期望raw)
TARGETS = [
    ("7E0", "7E8", "F42F", "Fuel level input %",        "x*20/51",        "231 (0xE7)"),
    ("714", "77E", "2206", "Fuel level [仪表] L",       "x",              "45 (0x2D)"),
    ("7E0", "7E8", "2206", "Fuel level [ECM] L",        "x",              "45 (0x2D)"),
    ("7E0", "7E8", "100C", "Fuel level variant L",      "x/100",          "4529 (0x11B1)"),
    ("7E0", "7E8", "14B4", "Fuel level input v1 L",     "x/100",          "4529 (0x11B1)"),
    ("7E0", "7E8", "24FC", "Fuel tank fill level L",    "x*1000/10000",   "453 (0x01C5)"),
    ("7E0", "7E8", "1008", "Fuel level % (旧,对照)",    "x(待定标)",      "当前用的油表刻度"),
]


async def run(args):
    async with BleakClient(args.address, timeout=20.0) as client:
        w, n, _ = await vp.resolve_gatt(client)
        elm = vp.Elm(client, w, n, verbose=False)
        await elm.start()
        await elm.init()
        await elm.send_ok("ATSP6")
        await elm.send_ok("ATH1")
        await elm.send_ok("ATCAF1")
        await elm.send_ok("ATST 32")

        lines = ["油量 DID 探测 %s" % datetime.datetime.now().isoformat(timespec="seconds")]
        print("=" * 96)
        print("Car Scanner 配置必须选混动版: Volkswagen MQB: Passat B8 GTE Hybrid")
        print("  (勿选燃油版 Passat B8 — 油箱 66L，混动版 50L，口径不同)")
        print("请先读 Car Scanner 当前油量升数，与下方返回值对照")
        print("=" * 96)
        for tx, rx, did, name, formula, expect in TARGETS:
            await elm.send_ok("ATSH " + tx, 0.8)
            await elm.send_ok("ATCRA " + rx, 0.8)
            raw = await elm.send("22" + did, 3.0)
            flat = " | ".join(vp.lines_of(raw)) if vp.lines_of(raw) else "无应答"
            print("%s->%s 22%s  %-24s 公式=%-14s 期望≈%s" % (tx, rx, did, name, formula, expect))
            print("      响应: %s" % flat)
            lines.append("%s->%s 22%s %s 公式=%s 期望=%s 响应=%s" % (
                tx, rx, did, name, formula, expect, flat))
        await elm.send_ok("ATCRA")
        await elm.send_ok("ATSH 7DF")
        await elm.stop()

    out = os.path.join(os.getcwd(), "fuel_probe_%s.txt" % datetime.datetime.now().strftime("%Y%m%d_%H%M%S"))
    with open(out, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
    print("报告:", out)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--address", required=True)
    asyncio.run(run(ap.parse_args()))


if __name__ == "__main__":
    main()
