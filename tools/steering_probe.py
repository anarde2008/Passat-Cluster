#!/usr/bin/env python3
"""方向盘转角 UDS DID 一次定表（真车、只读、符合数据完整性铁律）。

背景：Car Scanner 能从本车读到 [EPS] Steering wheel angle（如 22.94°），
证明 OBD 口经 UDS 可达；但本工程定表尚未收录该 DID。转向角周期报文
LWI_01(0x086)/LH_EPS_03(0x09F) 实测 OBD 口不转发，故只能走 UDS 物理寻址。

用法（车 READY、方向盘先回正）：
  1. 关正方向盘，先跑一次基线：
       python steering_probe.py --label 回正
  2. 方向盘向左打到明显角度（如左 90°）保持，再跑：
       python steering_probe.py --label 左打
  3. 方向盘向右打（如右 90°）保持，再跑：
       python steering_probe.py --label 右打

判读：找"三个 label 下数值单调变化（左<回正<右）、且回正接近 0"的 (tx,rx,did) 行。
该行即真实 DID，把 tx/rx/did 与标度填回 VendorTelemetryService.steeringCandidates。

安全：全程只发 22 读 DID，不发 ATZ/清码/会话切换/写入。
"""
import argparse, asyncio
from bleak import BleakClient
import vgate_probe as vp

# 候选物理寻址 × DID（覆盖 ABS/ESP、EPS 经网关、仪表转发；G85 常见 DID 08CA/088A）
CANDIDATES = [
    ("713", "77D", "08CA"),
    ("709", "789", "08CA"),
    ("714", "77E", "08CA"),
    ("710", "77A", "08CA"),
    ("713", "77D", "088A"),
    ("709", "789", "088A"),
    ("714", "77E", "088A"),
    ("7E1", "7E9", "08CA"),
    ("7E0", "7E8", "08CA"),
    ("714", "77E", "220C"),  # 已知温度 DID，做对照（应稳定不随方向盘变）
]


def decode(raw: str):
    """把 '62 08 CA xx xx ...' 文本解析出 16bit 有符号×0.1°，同时给原始字节。"""
    toks = raw.split()
    data = []
    for i, t in enumerate(toks):
        if len(t) == 2 and all(c in "0123456789ABCDEFabcdef" for c in t):
            # 找 '62' 后的 DID 回显，取其后的数据字节
            if t.upper() == "62" and i + 3 < len(toks):
                data = toks[i + 3:]
                break
    if len(data) < 2:
        return raw, None
    try:
        b0, b1 = int(data[0], 16), int(data[1], 16)
    except ValueError:
        return " ".join(data), None
    v = b0 * 256 + b1
    signed = v - 0x10000 if v >= 0x8000 else v
    return " ".join(data), round(signed * 0.1, 1)


async def run(args):
    async with BleakClient(args.address, timeout=20) as c:
        w, n, _ = await vp.resolve_gatt(c)
        e = vp.Elm(c, w, n, verbose=False)
        await e.start(); await e.init()
        for x in ['ATSP6', 'ATH1', 'ATCAF1', 'ATST 8']:
            await e.send_ok(x)
        print("== %s ==" % args.label)
        print("tx   rx   did   rawbytes                 deg")
        for tx, rx, did in CANDIDATES:
            await e.send_ok("ATSH " + tx, 0.2)
            await e.send_ok("ATCRA " + rx, 0.2)
            raw = await e.send("22" + did, 0.4)
            txt = " ".join(vp.lines_of(raw))
            rb, deg = decode(txt)
            print("%-4s %-4s %-5s %-24s %s" % (tx, rx, did, rb[:24], deg if deg is not None else "-"))
        await e.send_ok("ATCRA"); await e.send_ok("ATSH 7DF"); await e.stop()


if __name__ == '__main__':
    ap = argparse.ArgumentParser()
    ap.add_argument('--address', default='41:42:86:9B:88:BF')
    ap.add_argument('--label', default='回正')
    asyncio.run(run(ap.parse_args()))
