"""高价值未接信号 DID 探测（趁车在定表）。

目标：找出 Car Scanner 能读、APP 还没接/还在盲探的信号的精确 DID：
  1) 方向盘角度 [EPS] Steering wheel angle（Car Scanner 实测 22.94°）
  2) 12V 电流/电压 [GATE] Battery current 2.07A / voltage 14.67V
  3) 机油温度 [ECM] Engine oil temperature 17°C
  4) 控制电压 / 瞬时油耗等

Car Scanner 配置: Volkswagen MQB: Passat B8 GTE Hybrid
EPS 模块地址 0x44 → UDS 物理 709/789；ABS/ESP 03 → 713/77D。
部分 DID 需 Extended Diagnostic Session (10 03) 才响应。

用法: python extra_signals_probe.py --address 41:42:86:9B:88:BF
只读 22 请求。上车需 READY。
"""
import argparse
import asyncio
import datetime
import os
from bleak import BleakClient
import vgate_probe as vp

# (tx, rx, did, 名称, 期望/公式)
TARGETS = [
    # --- 方向盘角度：EPS 0x44 / ABS G85 ---
    ("709", "789", "08CA", "Lenkwinkel (EPS G85)", "signed x0.1° 期望≈229(22.9°)"),
    ("709", "789", "14B8", "Steering angle v1",    "signed x0.1°"),
    ("709", "789", "1424", "Steering angle v2",    "signed x0.1°"),
    ("713", "77D", "08CA", "Lenkwinkel (ABS G85)", "signed x0.1°"),
    ("713", "77D", "088A", "Steering angle alt",   "signed x0.1°"),
    # --- 12V 电池电流/电压：GATE 0x09 ---
    ("709", "789", "2A07", "Battery voltage",      "x/1000+4 → 14670(14.67V)"),
    ("714", "77E", "2A07", "Battery voltage [KLS]", "x/1000+4"),
    ("709", "789", "2A0B", "Battery current",      "signed x/100 → 207(2.07A)"),
    ("714", "77E", "2A0C", "Battery charge cond",  "x% → 94"),
    # --- 机油温度 [ECM] 17°C ---
    ("7E0", "7E8", "15C5", "Engine oil temp",      "x-40 → 57(17°C)"),
    ("7E0", "7E8", "F4C5", "Engine oil temp v2",   "x-40"),
    ("7E0", "7E8", "0105", "Coolant (PID style)",  "x-40"),
    # --- 控制电压 ---
    ("7E0", "7E8", "F442", "Control module voltage", "x/1000 → 14670"),
]


async def read_did(elm, tx, rx, did):
    await elm.send_ok("ATSH " + tx, 0.5)
    await elm.send_ok("ATCRA " + rx, 0.5)
    raw = await elm.send("22" + did, 2.0)
    return raw


async def run(args):
    lines = ["高价值信号 DID 探测 %s" % datetime.datetime.now().isoformat(timespec="seconds")]
    async with BleakClient(args.address, timeout=20.0) as client:
        w, n, _ = await vp.resolve_gatt(client)
        elm = vp.Elm(client, w, n, verbose=False)
        await elm.start()
        await elm.init()
        for cmd in ["ATSP6", "ATH1", "ATCAF1", "ATST 20"]:
            await elm.send_ok(cmd, 0.6)

        print("=" * 100)
        print("Car Scanner 配置: Volkswagen MQB: Passat B8 GTE Hybrid")
        print("锚点: 方向盘 22.94° | 12V 14.67V/2.07A | 机油温 17°C | 电池充电 94%")
        print("=" * 100)

        # 先试 Extended Session（部分 DID 需要），但 ABS/EPS 多数在默认会话即可
        for tx, rx, did, name, expect in TARGETS:
            raw = await read_did(elm, tx, rx, did)
            flat = " | ".join(vp.lines_of(raw)) if vp.lines_of(raw) else "无应答"
            hit = "★" if ("62" in flat and "7F" not in flat[:20]) else " "
            print("%s %s->%s 22%s  %-26s 期望=%s" % (hit, tx, rx, did, name, expect))
            print("      响应: %s" % flat)
            lines.append("%s %s->%s 22%s %s 期望=%s 响应=%s" % (
                hit, tx, rx, did, name, expect, flat))

        await elm.send_ok("ATCRA")
        await elm.send_ok("ATSH 7DF")
        await elm.stop()

    out = os.path.join(os.getcwd(), "extra_signals_%s.txt" % datetime.datetime.now().strftime("%Y%m%d_%H%M%S"))
    with open(out, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
    print("报告:", out)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--address", required=True)
    asyncio.run(run(ap.parse_args()))


if __name__ == "__main__":
    main()
