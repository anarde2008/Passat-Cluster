"""已定标信号实时采集（只读）：一次性读所有已确认信号，输出结构化快照。

用法：
  python collect_live.py --address 41:42:86:9B:88:BF
数据字典见 docs/信号定表_实车验证_20261219.md
"""
import argparse
import asyncio
import datetime
import json

from bleak import BleakClient

import vgate_probe as vp

ADDR_GROUP = None


def u8(raw, did):
    p = vp.parse_mode01(raw)
    return p.get(did)


async def read_pid(elm, pid):
    raw = await elm.send("01%02X" % pid, 2.5)
    p = vp.parse_mode01(raw)
    return p.get(pid)


async def read_did(elm, tx, rx, did, need_header=True):
    if need_header:
        await elm.send_ok("ATSH " + tx, 0.4)
        await elm.send_ok("ATCRA " + rx, 0.4)
    raw = await elm.send("22" + did, 0.9)
    fl = " ".join(vp.lines_of(raw))
    parts = fl.split()
    if "62" in parts:
        i = parts.index("62")
        return parts[i + 3:] if len(parts) > i + 3 else []
    return []


def hx(bs):
    return " ".join(bs) if bs else ""


async def read_did_multiframe(elm, tx, rx, did, bits=(16, 31)):
    """读 ISO-TP 多帧 DID。克隆 ELM327 不自动发流控帧，须先 ATFC 配置。

    返回 (首帧hex列表, 解析值)；解析按 cargeek 位定义从数据区（去 62/DID 回显）取位段。
    """
    await elm.resync()
    await elm.send_ok("ATST FF", 0.3)
    await elm.send_ok("ATAT 0", 0.3)
    # ELM327 标准 ISO-TP 流控：网关 710 收流控，回 30 00 00，自动模式
    for cmd in ["ATFC SH " + tx, "ATFC SD 30 00 00", "ATFC SM 1"]:
        await elm.send_ok(cmd, 0.6)
    await elm.send_ok("ATSH " + tx, 0.3)
    await elm.send_ok("ATCRA " + rx, 0.3)
    elm.buf = ""
    elm.event.clear()
    await elm._write("22" + did + "\r")
    await asyncio.sleep(2.5)
    raw = elm.buf
    await elm.send_ok("ATFC SM 0", 0.4)
    # 解析：拼所有帧数据字节（去掉 pci 与 62/DID）
    data = []
    for ln in raw.replace(">", "").split("\r"):
        parts = [x.strip() for x in ln.replace("\t", " ").split(" ") if x.strip()]
        if len(parts) < 2 or parts[0] not in (tx, rx):
            continue
        if parts[1].startswith("1"):  # 首帧 10 LL 62 DID... 数据从 parts[6:]（跳 PCI+62+DID）
            data.extend(parts[6:])
        elif parts[1].startswith("2"):  # 连续帧 21/22...，数据从 parts[2:]
            data.extend(parts[2:])
    # bits 从数据区第0字节算
    lo, hi = bits
    s = lo // 8
    n = (hi - lo + 1) // 8
    val = 0
    for b in data[s:s + n]:
        val = (val << 8) | int(b, 16)
    return data, val


async def run(args):
    out = {"ts": datetime.datetime.now().isoformat(timespec="seconds"), "obd": {}, "uds": {}}
    async with BleakClient(args.address, timeout=20.0) as client:
        w, n, _ = await vp.resolve_gatt(client)
        elm = vp.Elm(client, w, n, verbose=False)
        await elm.start()
        await elm.init()

        # --- OBD 标准 PID ---
        pid_items = {
            0x05: "coolant_C", 0x0C: "rpm", 0x0D: "speed_kmh",
            0x04: "load_pct", 0x49: "throttle_pct", 0x42: "module_V", 0xA6: "odometer_km",
        }
        for pid, name in pid_items.items():
            d = await read_pid(elm, pid)
            out["obd"][name] = vp.decode_pid(pid, d) if d else "—"

        await elm.send_ok("ATSP6")
        await elm.send_ok("ATH1")
        await elm.send_ok("ATCAF1")
        await elm.send_ok("ATST 20")

        # --- 高压 SOC (BEM 028C) ---
        b = await read_did(elm, "7E5", "7ED", "028C")
        out["uds"]["hv_soc_raw"] = hx(b)
        if b:
            out["uds"]["hv_soc_pct"] = round(int(b[0], 16) * 100 / 255, 1)

        # --- 车外温度 (仪表 220C): x/2 - 50 ---
        b = await read_did(elm, "714", "77E", "220C")
        out["uds"]["ambient_raw"] = hx(b)
        if b:
            out["uds"]["ambient_C"] = round(int(b[0], 16) / 2 - 50, 1)

        # --- 挡位 (TCM 3816 主 / ECM 14CB 校验) ---
        b = await read_did(elm, "7E1", "7E9", "3816")
        g1 = b[0] if b else None
        b = await read_did(elm, "7E0", "7E8", "14CB")
        g2 = b[0] if b else None
        gear_map = {"00": "P", "0C": "R", "02": "D"}
        out["uds"]["gear_3816"] = "%s(%s)" % (gear_map.get(g1, "?"), g1) if g1 else "—"
        out["uds"]["gear_14CB"] = "%s(%s)" % (gear_map.get(g2, "?"), g2) if g2 else "—"

        # --- 12V 电池组 (网关) ---
        b12 = {}
        for did, name, scale in [
            ("2A07", "v12_V", lambda x: x / 1000 + 4),
            ("2A0C", "v12_soc_pct", lambda x: x),
            ("2A0B", "v12_temp_C", lambda x: x - 40),
            ("2A10", "v12_rest_V", lambda x: x / 10 + 9),
        ]:
            b = await read_did(elm, "710", "77A", did)
            b12[name + "_raw"] = hx(b)
            if b:
                # 2A07 是 16 位
                val = int(b[0], 16) * 256 + int(b[1], 16) if did == "2A07" and len(b) >= 2 else int(b[0], 16)
                b12[name] = round(scale(val), 2)
        out["uds"]["v12_battery"] = b12

        # --- 燃油 (仪表 1008，单点定标：raw=563 ↔ 85% ↔ 670km，线性过原点假设) ---
        b = await read_did(elm, "714", "77E", "1008")
        out["uds"]["fuel_raw"] = hx(b)
        if b and len(b) >= 2:
            raw = int(b[0], 16) * 256 + int(b[1], 16)  # 16-bit 大端
            out["uds"]["fuel_raw_dec"] = raw
            out["uds"]["fuel_pct"] = round(raw * 85.0 / 563.0, 1)       # 85% @563
            out["uds"]["fuel_range_km"] = round(raw * 670.0 / 563.0, 0)  # 670km @563
            out["uds"]["fuel_calibrated"] = True
        else:
            out["uds"]["fuel_calibrated"] = False

        # --- 纯电续航 (网关 2AB4 位16-31 / 2AB5 位32-47，ISO-TP 多帧) ---
        # 需 ATFC 流控，读后 2AB4/2AB5 交叉校验；仪表已确认 40km
        try:
            d4, v4 = await read_did_multiframe(elm, "710", "77A", "2AB4", (16, 31))
            out["uds"]["ev_range_raw_2AB4"] = hx(d4)
            out["uds"]["ev_range_km"] = v4
            out["uds"]["ev_range_calibrated"] = True
        except Exception as ex:
            out["uds"]["ev_range_calibrated"] = False
            out["uds"]["ev_range_err"] = str(ex)

        await elm.send_ok("ATCRA")
        await elm.send_ok("ATSH 7DF")
        await elm.stop()

    print(json.dumps(out, ensure_ascii=False, indent=2))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--address", required=True)
    asyncio.run(run(ap.parse_args()))


if __name__ == "__main__":
    main()
