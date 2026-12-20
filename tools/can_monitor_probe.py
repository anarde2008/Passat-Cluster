"""MQB CAN 广播帧监听：方向盘角度(LWI_01 0x086) + 刹车/踏板相关帧。

关键认知：MQB 平台方向盘角度(G85)不是 UDS DID，而是 CAN 广播帧，
  - 0x086 LWI_01: LWI_Lenkradwinkel 16bit 小端 ×0.1° + 符号位(bit29)
  - Car Scanner 能读到 22.94° 就是监听这条帧，所以用 22 读 DID 全被拒(7F2231)
本脚本用 ELM327 ATMA 监听总线帧，这是正确方法。

锚点(Car Scanner, READY): 方向盘 22.94°
用法: python can_monitor_probe.py --address 41:42:86:9B:88:BF
监听时请左右打方向盘、踩刹车做动态对照。
"""
import argparse
import asyncio
import datetime
import os
from bleak import BleakClient
import vgate_probe as vp

# 要监听的 CAN 帧 + 解码说明
WATCH = [
    ("086", "LWI_01 方向盘角度 G85", "16bit LE ×0.1°, 符号位bit29"),
    ("100", "ESP_01 车速/轮速", "车速 32|16@LE ×0.01km/h"),
    ("103", "ESP_03 轮速", "12bit each ×0.1km/h"),
]


def parse_lwi(frames):
    """解析 0x086 LWI_01 的方向盘角度。
    帧格式: 8 字节, LWI_Lenkradwinkel = 13|16@LE (bit13起16位小端), 符号位 bit29。
    实用近似: 取 byte1..2 组成小端值 ×0.1, 符号看 bit29(byte3 bit5)。
    """
    out = []
    for ln in frames:
        toks = ln.replace("\t", " ").split()
        # 形如 "086 08 11 0A 80 ..." 或 "11 0A 80 ..."
        bs = []
        for t in toks:
            t = t.strip()
            if len(t) == 2:
                try:
                    bs.append(int(t, 16))
                except ValueError:
                    pass
        # 去掉开头的 CAN ID(3字符)若被分开
        if bs and len(bs) >= 5:
            data = bs[-8:]  # 最后 8 字节为数据区
            if len(data) >= 4:
                # bit13 起 16 位 = byte1 低3位 + byte2 + byte3 高5位(近似用 byte1..2)
                raw = data[1] | (data[2] << 8)
                sign = (data[3] >> 5) & 0x01  # bit29 近似落在 byte3 bit5
                deg = raw * 0.1 * (-1 if sign else 1)
                out.append((raw, sign, round(deg, 1), " ".join("%02X" % b for b in data)))
    return out


async def run(args):
    lines = ["CAN 广播帧监听 %s" % datetime.datetime.now().isoformat(timespec="seconds")]
    async with BleakClient(args.address, timeout=20.0) as client:
        w, n, _ = await vp.resolve_gatt(client)
        elm = vp.Elm(client, w, n, verbose=False)
        await elm.start()
        await elm.init()

        print("=" * 90)
        print("锚点: 方向盘 22.94° (Car Scanner) | 请左右打方向/踩刹车做动态对照")
        print("=" * 90)

        for cid, name, note in WATCH:
            print("\n### 监听 %s (%s) — %s ###" % (cid, name, note))
            raw = await elm.monitor(cid, args.seconds)
            frs = vp.lines_of(raw)
            print("收到帧数:", len(frs))
            for f in frs[:12]:
                print("  ", f)
            lines.append("%s %s: %d帧" % (cid, name, len(frs)))
            lines += ["  " + f for f in frs[:20]]
            if cid == "086":
                parsed = parse_lwi(frs)
                print("  --- 方向盘角度解析 (raw, sign, deg, data) ---")
                for p in parsed[:12]:
                    print("   ", p)
                lines += ["   LWI %s" % str(p) for p in parsed[:20]]

        # 顺便全总线监听 3 秒，抓所有活跃帧 ID（找踏板/刹车相关）
        print("\n### 全总线监听 3 秒（找活跃帧 ID）###")
        raw = await elm.monitor("all", 3.0)
        frs = vp.lines_of(raw)
        ids = {}
        for f in frs:
            toks = f.replace("\t", " ").split()
            if toks and len(toks[0]) == 3:
                ids[toks[0]] = ids.get(toks[0], 0) + 1
        print("活跃帧 ID (次数):", sorted(ids.items(), key=lambda x: -x[1])[:30])
        lines.append("全总线活跃ID: " + str(sorted(ids.items(), key=lambda x: -x[1])[:40]))

        await elm.stop()

    out = os.path.join(os.getcwd(), "can_monitor_%s.txt" % datetime.datetime.now().strftime("%Y%m%d_%H%M%S"))
    with open(out, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
    print("\n报告:", out)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--address", required=True)
    ap.add_argument("--seconds", type=float, default=4.0)
    asyncio.run(run(ap.parse_args()))


if __name__ == "__main__":
    main()
