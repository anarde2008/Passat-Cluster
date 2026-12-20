"""方向盘角度换地址重探 + 刹车踏板 DID 探测（第二辆车旁任务）。

背景：
- 方向盘角度：Car Scanner 实测 [EPS] Steering wheel angle = 22.94°。
  之前只试 709/789(全 NO DATA) 与 713/77D(扩展会话下 DID 全被 7F2231 拒)。
  本轮换地址：711/77B、746/7B0、712/77C、716/780 等网关后 EPS/ABS 候选，
  并试 03 会话 + 常见 G85 DID(08CA/088A/14B8/1424/2Axx/F4xx)。
- 刹车踏板：Car Scanner 实测 [ECM] Brake pressure = 0 MPa（ECM 私有 DID，7E0/7E8）。
  试常见 VAG 刹车 DID，静止时值为 0 属正常（判据是能否返回 62 + 合理长度）。

锚点（Car Scanner，需 READY）：
  方向盘 22.94°  →  有符号16bit ×0.1 ≈ 229(0x00E5) 或 ×0.01 ≈ 2294(0x08F6)
  刹车压力 0 MPa →  返回 0 或偏移后的零点

用法: python pedal_steering_probe.py --address 41:42:86:9B:88:BF
只读 22 请求。上车需 READY，最好有人打一点方向 / 踩一脚刹车做动态对照。
"""
import argparse
import asyncio
import datetime
import os
from bleak import BleakClient
import vgate_probe as vp

# ---- 方向盘角度：换地址 × DID 矩阵 ----
STEER_ADDRS = [
    ("744", "7AE"),  # ★ 模块44 转向机(EPS)标准地址，rx=tx+0x6A，uds_probe.py 实测过
    ("746", "7B0"),  # EPS 另一常见物理地址
    ("711", "77B"),  # 模块17 仪表
    ("712", "77C"),  # ABS/SMK
    ("716", "780"),
    ("714", "77E"),  # 仪表转发
]
STEER_DIDS = ["08CA", "088A", "14B8", "1424", "2A0A", "F4A0"]

# ---- 刹车踏板：ECM/ABS 私有 DID ----
BRAKE_TARGETS = [
    ("7E0", "7E8", "15C9"),  # brake pedal value 候选
    ("7E0", "7E8", "14B0"),
    ("7E0", "7E8", "2008"),
    ("7E0", "7E8", "F40C"),
    ("713", "77D", "08C9"),  # ABS brake pressure 候选
    ("713", "77D", "1808"),
    ("711", "77B", "2A0A"),
]


async def ask(elm, tx, rx, cmd, timeout=1.8):
    await elm.send_ok("ATSH " + tx, 0.4)
    await elm.send_ok("ATCRA " + rx, 0.4)
    return await elm.send(cmd, timeout)


def flat(raw):
    return " | ".join(vp.lines_of(raw)) if vp.lines_of(raw) else "无应答"


async def run(args):
    lines = ["踏板/方向盘 DID 探测 %s" % datetime.datetime.now().isoformat(timespec="seconds")]
    async with BleakClient(args.address, timeout=20.0) as client:
        w, n, _ = await vp.resolve_gatt(client)
        elm = vp.Elm(client, w, n, verbose=False)
        await elm.start(); await elm.init()
        for cmd in ["ATSP6", "ATH1", "ATCAF1", "ATST 20"]:
            await elm.send_ok(cmd, 0.6)

        print("=" * 100)
        print("锚点: 方向盘 22.94° (≈0x00E5 ×0.1) | 刹车压力 0 MPa")
        print("提示: 探测时打一点方向/踩刹车做动态对照更准")
        print("=" * 100)

        # --- 方向盘：换地址 ---
        print("\n### 方向盘角度（换地址 × DID）###")
        for tx, rx in STEER_ADDRS:
            # 每个地址先进扩展会话（部分 DID 需要）
            sess = flat(await ask(elm, tx, rx, "1003", 1.5))
            print("\n[%s->%s] 10 03: %s" % (tx, rx, sess))
            lines.append("%s->%s 1003: %s" % (tx, rx, sess))
            for did in STEER_DIDS:
                raw = await ask(elm, tx, rx, "22" + did)
                f = flat(raw)
                mark = " ★" if ("62" in f and "7F" not in f[:24]) else ""
                # 只打印有实质响应(非 7F2231/NO DATA)的，减少噪声
                if "7F" in f[:24] or "NO DATA" in f:
                    print("   %s : %s" % (did, f))
                else:
                    print("   %s : %s%s" % (did, f, mark))
                lines.append("  %s->%s 22%s: %s" % (tx, rx, did, f))

        # --- 刹车踏板 ---
        print("\n### 刹车踏板（ECM/ABS DID）###")
        for tx, rx, did in BRAKE_TARGETS:
            raw = await ask(elm, tx, rx, "22" + did)
            f = flat(raw)
            mark = " ★" if ("62" in f and "7F" not in f[:24]) else ""
            print("%s->%s 22%s: %s%s" % (tx, rx, did, f, mark))
            lines.append("  %s->%s 22%s: %s" % (tx, rx, did, f))

        await elm.send_ok("ATCRA")
        await elm.send_ok("ATSH 7DF")
        await elm.stop()

    out = os.path.join(os.getcwd(), "pedal_steering_%s.txt" % datetime.datetime.now().strftime("%Y%m%d_%H%M%S"))
    with open(out, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
    print("\n报告:", out)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--address", required=True)
    asyncio.run(run(ap.parse_args()))


if __name__ == "__main__":
    main()
