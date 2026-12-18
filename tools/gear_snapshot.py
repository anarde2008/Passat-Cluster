"""挡位瞬时快照：一次性读所有挡位候选 DID 的当前值，用于严格同步差分。

用法：
  python gear_snapshot.py --address 41:42:86:9B:88:BF
"""
import argparse
import asyncio
import datetime
import os

from bleak import BleakClient

import vgate_probe as vp

# (tx, rx, did, 说明)
PROBES = [
    ("710", "77A", "2A0B", "网关2A0B"),
    ("710", "77A", "2A0C", "网关2A0C"),
    ("710", "77A", "2A10", "网关2A10"),
    ("7E1", "7E9", "3814", "TCM3814"),
    ("7E1", "7E9", "3816", "TCM3816"),
    ("7E1", "7E9", "100D", "TCM100D"),
    ("7E0", "7E8", "14CB", "ECM14CB"),
]


async def run(args):
    async with BleakClient(args.address, timeout=20.0) as client:
        w, n, _ = await vp.resolve_gatt(client)
        elm = vp.Elm(client, w, n, verbose=False)
        await elm.start()
        await elm.init()
        for c in ["ATSP6", "ATH1", "ATCAF1", "ATST 20"]:
            await elm.send_ok(c)
        lines = ["挡位瞬时快照 %s  %s" % (args.label, datetime.datetime.now().isoformat(timespec="seconds"))]
        last_tx = None
        for tx, rx, did, name in PROBES:
            if tx != last_tx:
                await elm.send_ok("ATSH " + tx, 0.4)
                await elm.send_ok("ATCRA " + rx, 0.4)
                last_tx = tx
            raw = await elm.send("22" + did, 0.9)
            fl = " ".join(vp.lines_of(raw))
            parts = fl.split()
            data = ""
            if "62" in parts:
                i = parts.index("62")
                data = " ".join(parts[i + 3:]) if len(parts) > i + 3 else ""
            line = "%-10s 22%-5s -> %s" % (name, did, data if data else fl if fl else "无应答")
            print(line)
            lines.append(line)
        await elm.send_ok("ATCRA")
        await elm.send_ok("ATSH 7DF")
        await elm.stop()
    out = os.path.join(os.getcwd(), "gear_snapshot_%s.txt" % datetime.datetime.now().strftime("%Y%m%d_%H%M%S"))
    with open(out, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
    print("报告:", out)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--address", required=True)
    ap.add_argument("--label", default="")
    asyncio.run(run(ap.parse_args()))


if __name__ == "__main__":
    main()
