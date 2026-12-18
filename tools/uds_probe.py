"""UDS ReadDataByIdentifier 只读探测（复用 vgate_probe 的 ELM327/BLE 层）。

用法：
  python uds_probe.py --address 41:42:86:9B:88:BF
  python uds_probe.py --address ... --group gear      # 只跑挡位组
  python uds_probe.py --address ... --group battery
"""
import argparse
import asyncio
import datetime
import os

from bleak import BleakClient

import vgate_probe as vp

# ── SOC 口径（用户 2026-12-19 确认：仪表本身无 SOC 读数）────────────────
# 主口径：22 028C (7E5→7ED) 单字节百分比编码，SOC% = byte × 100 ÷ 255
#         实测应答 0xEB=235 → 92.16% ≈ 92%，后续 App 显示以此为准。
# 弃用：1DD0÷2(=99%)、1164÷100(=98.9%) —— 曾误以为对应仪表读数，用户澄清仪表无读数，弃用。
# ────────────────────────────────────────────────────────────────────────
# (发送ID, 期望响应ID, DID, 名称, 分组)
TARGETS = [
    # 挡位（P/R/N/D 差分找真值；14CB/3816 已验证 P、R 均返回 00，疑非实时挡位）
    ("7E1", "7E9", "210F", "挡位 current/shift gear", "gear"),
    ("7E0", "7E8", "100D", "当前挡位 100D", "gear"),
    ("7E0", "7E8", "14CB", "挡位 14CB", "gear"),
    ("7E0", "7E8", "15AA", "选挡 15AA", "gear"),
    ("7E1", "7E9", "3816", "挡位 3816", "gear"),
    ("7E1", "7E9", "70D1", "换挡过程 70D1", "gear"),
    ("7E0", "7E8", "3EDE", "当前挡位 3EDE", "gear"),
    ("7E1", "7E9", "7050", "选挡 7050", "gear"),
    ("7E0", "7E8", "21A0", "挡位候选 21A0", "gear"),
    ("7E1", "7E9", "2A0B", "TCM当前挡位 2A0B", "gear"),
    ("7E1", "7E9", "2A0C", "TCM选挡杆 2A0C", "gear"),
    ("7E1", "7E9", "2A0D", "TCM挡位 2A0D", "gear"),
    ("710", "77A", "2A0B", "网关挡位 2A0B", "gear"),
    # 高压电池 SOC / 电量
    ("7E5", "7ED", "028C", "★SOC主口径 028C(×100/255)", "battery"),
    ("7E0", "7E8", "08D2", "HV SOC display 08D2", "battery"),
    ("7E0", "7E8", "1156", "HV charge 1156", "battery"),
    ("7E0", "7E8", "1164", "HV charge display 1164(弃用)", "battery"),
    ("7E0", "7E8", "F45B", "HV remaining charge F45B", "battery"),
    ("744", "7AE", "1DD0", "HV SOC display 1DD0(弃用÷2)", "battery"),
    ("7E5", "7ED", "1801", "HV voltage 1801", "battery"),
    ("7E5", "7ED", "1802", "HV current 1802", "battery"),
    ("710", "77A", "2AB8", "HV energy 2AB8 (gateway)", "battery"),
    ("710", "77A", "2AF7", "12V battery 2AF7 (gateway)", "battery"),
    # 车身/温度/油量候选
    ("710", "77A", "2A0C", "12V SOC 2A0C", "body"),
    ("714", "77E", "2211", "仪表 2211", "body"),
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
        lines = ["UDS 只读 DID 探测 %s" % datetime.datetime.now().isoformat(timespec="seconds")]
        for tx, rx, did, name, group in TARGETS:
            if args.group != "all" and group != args.group:
                continue
            await elm.send_ok("ATSH " + tx, 0.8)
            await elm.send_ok("ATCRA " + rx, 0.8)
            raw = await elm.send("22" + did, 3.0)
            flat = " | ".join(vp.lines_of(raw)) if vp.lines_of(raw) else "无应答"
            line = "%-4s -> %-4s 22%-4s %-32s %s" % (tx, rx, did, name, flat)
            print(line)
            lines.append(line)
        await elm.send_ok("ATCRA")
        await elm.send_ok("ATSH 7DF")
        await elm.stop()
    out = os.path.join(os.getcwd(), "uds_probe_%s.txt" % datetime.datetime.now().strftime("%Y%m%d_%H%M%S"))
    with open(out, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
    print("报告:", out)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--address", required=True)
    ap.add_argument("--group", default="all", choices=["all", "gear", "battery", "body"])
    asyncio.run(run(ap.parse_args()))


if __name__ == "__main__":
    main()
