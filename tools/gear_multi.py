"""挡位差分：在 N 秒内同步轮询同一 ECU 的多个 DID，带时间戳。

用法：
  python gear_multi.py --address 41:42:86:9B:88:BF --tx 710 --rx 77A --dids 2A0B,2A0C,2A10 --seconds 24
"""
import argparse
import asyncio
import datetime
import os
import time

from bleak import BleakClient

import vgate_probe as vp


async def run(args):
    dids = [d.strip().upper() for d in args.dids.split(",") if d.strip()]
    async with BleakClient(args.address, timeout=20.0) as client:
        w, n, _ = await vp.resolve_gatt(client)
        elm = vp.Elm(client, w, n, verbose=False)
        await elm.start()
        await elm.init()
        for c in ["ATSP6", "ATH1", "ATCAF1", "ATST 20"]:
            await elm.send_ok(c)
        await elm.send_ok("ATSH " + args.tx, 0.5)
        await elm.send_ok("ATCRA " + args.rx, 0.5)

        rows = []
        t0 = time.monotonic()
        print("采样 %.1fs  DID=%s" % (args.seconds, ",".join(dids)))
        while time.monotonic() - t0 < args.seconds:
            stamp = time.monotonic() - t0
            vals = []
            for did in dids:
                raw = await elm.send("22" + did, 0.7)
                fl = " ".join(vp.lines_of(raw))
                # 提取响应数据字节（"62 xx xx <data>" 里的 data）
                data = ""
                parts = fl.split()
                if "62" in parts:
                    i = parts.index("62")
                    data = " ".join(parts[i + 3:]) if len(parts) > i + 3 else ""
                vals.append(data if data else "—")
            rows.append((stamp, vals))
            print("%6.2fs  %s" % (stamp, " | ".join("%s:%s" % (d, v) for d, v in zip(dids, vals))))

        await elm.send_ok("ATCRA")
        await elm.send_ok("ATSH 7DF")
        await elm.stop()

    out = os.path.join(os.getcwd(), "gear_multi_%s.txt" % datetime.datetime.now().strftime("%Y%m%d_%H%M%S"))
    with open(out, "w", encoding="utf-8") as f:
        f.write("挡位多DID轮询 %s  %s\n" % (",".join(dids), datetime.datetime.now().isoformat(timespec="seconds")))
        f.write("节奏: 0-4s=P, 4-8s=R, 8-12s=N, 12-16s=D, 16-20s=N, 20-24s=P\n\n")
        for stamp, vals in rows:
            f.write("%6.2fs  %s\n" % (stamp, " | ".join(vals)))
    print("报告:", out)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--address", required=True)
    ap.add_argument("--tx", default="710")
    ap.add_argument("--rx", default="77A")
    ap.add_argument("--dids", default="2A0B,2A0C,2A10")
    ap.add_argument("--seconds", type=float, default=24.0)
    asyncio.run(run(ap.parse_args()))


if __name__ == "__main__":
    main()
