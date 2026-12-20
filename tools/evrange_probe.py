"""纯电续航 2AB4/2AB5 字节布局探测（查 APP 显示 0km 的根因）。

背景：定表记录网关 710→77A 的 22 2AB4 是多帧（13 字节），
数据 `02 95 00 28`，位16-31 = 0x0028 = 40km。但 APP 上车实测显示 0km。
本脚本打印原始多帧字节 + 逐个 16bit 位段的值，一次上车即可判定：
  - 若返回全 0 / 无应答  → 流控没起来（克隆 ELM327 多帧问题）
  - 若 40 出现在别的字节偏移 → APP 解析偏移错了，改代码即可

用法：
  python evrange_probe.py --address 41:42:86:9B:88:BF

上车需 READY 状态。只发只读 UDS 0x22 请求。
"""
import argparse
import asyncio
import datetime
import os

from bleak import BleakClient

import vgate_probe as vp
import collect_live as cl


async def probe_did(elm, label, tx, rx, did):
    print("=" * 90)
    print("%s  710/77A 22%s" % (label, did))
    data, val = await cl.read_did_multiframe(elm, tx, rx, did, bits=(0, 15))
    print("  解析数据字节(%d): %s" % (len(data), " ".join(data)))
    # 逐字节对尝试所有 16bit 位段，找哪个 = 40（定表锚点）
    for i in range(0, max(1, len(data) - 1)):
        pair = data[i:i + 2]
        if len(pair) < 2:
            continue
        v16 = (int(pair[0], 16) << 8) | int(pair[1], 16)
        mark = "  <== 40km!" if v16 == 40 else ""
        print("   字节[%d:%d] = %s = %d%s" % (i, i + 1, " ".join(pair), v16, mark))
    return data


async def run(args):
    lines = ["纯电续航字节布局探测 %s" % datetime.datetime.now().isoformat(timespec="seconds")]
    async with BleakClient(args.address, timeout=20.0) as client:
        w, n, _ = await vp.resolve_gatt(client)
        elm = vp.Elm(client, w, n, verbose=False)
        await elm.start()
        await elm.init()
        await elm.send_ok("ATSP6")
        await elm.send_ok("ATH1")
        await elm.send_ok("ATCAF1")
        await elm.send_ok("ATST 32")

        print("上车请确认：车已 READY、适配器插好、无其他设备占用")
        for label, did in [("纯电续航 A", "2AB4"), ("纯电续航 B", "2AB5")]:
            data = await probe_did(elm, label, "710", "77A", did)
            lines.append("%s 22%s 数据字节: %s" % (label, did, " ".join(data)))

        await elm.send_ok("ATCRA")
        await elm.send_ok("ATSH 7DF")
        await elm.stop()

    out = os.path.join(os.getcwd(), "evrange_probe_%s.txt" % datetime.datetime.now().strftime("%Y%m%d_%H%M%S"))
    with open(out, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
    print("报告:", out)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--address", required=True)
    asyncio.run(run(ap.parse_args()))


if __name__ == "__main__":
    main()
