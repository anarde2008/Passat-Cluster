"""挡位时间轴采样：在 N 秒内反复读一个 UDS DID，带时间戳，用于换挡差分对齐。

典型用法（网关 2A0B 挡位候选）：
  python gear_trace.py --address 41:42:86:9B:88:BF --tx 710 --rx 77A --did 2A0B --seconds 24
"""
import argparse
import asyncio
import datetime
import os
import time

from bleak import BleakClient

import vgate_probe as vp


async def run(args):
    async with BleakClient(args.address, timeout=20.0) as client:
        w, n, _ = await vp.resolve_gatt(client)
        elm = vp.Elm(client, w, n, verbose=False)
        await elm.start()
        await elm.init()
        for c in ["ATSP6", "ATH1", "ATCAF1", "ATST 32"]:
            await elm.send_ok(c)
        await elm.send_ok("ATSH " + args.tx, 0.8)
        await elm.send_ok("ATCRA " + args.rx, 0.8)

        rows = []
        t0 = time.monotonic()
        print("采样开始 %.1fs，DID=22%s，请按节奏换挡" % (args.seconds, args.did))
        while time.monotonic() - t0 < args.seconds:
            raw = await elm.send("22" + args.did, 1.5)
            flat = " | ".join(vp.lines_of(raw)) if vp.lines_of(raw) else "无应答"
            el = time.monotonic() - t0
            rows.append((el, flat))
            print("%6.2fs  %s" % (el, flat))

        await elm.send_ok("ATCRA")
        await elm.send_ok("ATSH 7DF")
        await elm.stop()

    out = os.path.join(os.getcwd(), "gear_trace_%s.txt" % datetime.datetime.now().strftime("%Y%m%d_%H%M%S"))
    with open(out, "w", encoding="utf-8") as f:
        f.write("挡位时间轴采样 22%s  %s\n" % (args.did, datetime.datetime.now().isoformat(timespec="seconds")))
        f.write("请对照动作表：0-4s=P, 4-8s=R, 8-12s=N, 12-16s=D, 16-20s=N, 20-24s=P\n\n")
        for el, flat in rows:
            f.write("%6.2fs  %s\n" % (el, flat))
    print("报告:", out)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--address", required=True)
    ap.add_argument("--tx", default="710")
    ap.add_argument("--rx", default="77A")
    ap.add_argument("--did", default="2A0B")
    ap.add_argument("--seconds", type=float, default=24.0)
    asyncio.run(run(ap.parse_args()))


if __name__ == "__main__":
    main()
