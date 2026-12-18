#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
Vgate iCar Pro 2S（BLE，名 IOS-Vlink）实车探测脚本 —— Windows / macOS 通用（不需要 iPhone）
依赖：pip install bleak

用途（手机 App 调试之前的“前期取事实”）：
  1) 扫描附近 BLE 设备，确认适配器名字 / 信号强度
  2) 自动识别 GATT（优先 18F0 / 2AF0(notify) / 2AF1(write)），完成 ELM327 初始化
  3) 读取适配器信息 / 协议 / VIN / 支持位图 / 逐个 PID 实测
  4) 只读 UDS 探测（22 F1 87 读零件号）：广播 + 常用物理地址
  5) 可选：ATCRA + ATMA 监听某个 CAN ID 若干秒（查转向灯 / ACC / 挡位候选帧）
  6) 把全部结果写入 vgate_probe_report_*.txt，发给 AI 或直接对照 App 的“协议探测台”

用法：
  python vgate_probe.py scan
  python vgate_probe.py report
  python vgate_probe.py report --name IOS-Vlink --address <BLE MAC/UUID>
  python vgate_probe.py report --monitor 366:6,65A:6
  python vgate_probe.py monitor 366 5

上车注意：
  * 适配器插进 OBD 口，点火开关拧到 ON（不用启动发动机；测转向灯/ACC 时按提示操作）。
  * 只发只读请求：Mode 01/09 读取、UDS 0x22 ReadDataByIdentifier。绝不发清码(0x14)/写(0x2E)/例程(0x31)。
  * Windows 首次使用请在“设置 → 蓝牙和其他设备”打开蓝牙；脚本会直接走 BLE GATT，不需要配对码。
"""
import argparse
import asyncio
import datetime as dt
import os
import sys

try:
    from bleak import BleakClient, BleakScanner
except Exception as exc:  # pragma: no cover
    print("需要 bleak：pip install bleak  (", exc, ")")
    raise SystemExit(2)

VIN_CMD = "0902"
PID_NAMES = {
    0x04: ("发动机负荷", "%"), 0x05: ("冷却液温度", "°C"), 0x0B: ("进气歧管压力", "kPa"),
    0x0C: ("发动机转速", "rpm"), 0x0D: ("车速", "km/h"), 0x0F: ("进气温度", "°C"),
    0x10: ("空气流量", "g/s"), 0x11: ("节气门位置", "%"), 0x1C: ("OBD 标准", ""),
    0x1F: ("发动机运行时间", "s"), 0x21: ("故障灯亮后里程", "km"), 0x2F: ("燃油液位", "%"),
    0x31: ("清码后里程", "km"), 0x33: ("大气压力", "kPa"), 0x42: ("控制模块电压", "V"),
    0x46: ("环境温度", "°C"), 0x49: ("油门踏板位置", "%"), 0x4D: ("故障灯亮后时间", "min"),
    0x51: ("燃料类型", ""), 0x5C: ("机油温度", "°C"), 0xA6: ("总里程(OBD)", "km"),
}
MASK_PIDS = {0x00, 0x20, 0x40, 0x60, 0x80, 0xA0}
UDS_CANDIDATES = [
    ("7E0", "7E8"), ("7E1", "7E9"), ("7E2", "7EA"), ("7E3", "7EB"),
    ("713", "77D"), ("712", "77C"), ("714", "77E"), ("715", "77F"),
    ("710", "77A"), ("711", "77B"), ("716", "780"),
    ("746", "7B0"), ("752", "7BC"), ("753", "7BD"),
]


# --------------------------------------------------------------------------- #
# ELM327 over BLE
# --------------------------------------------------------------------------- #
class Elm:
    def __init__(self, client, write_uuid, notify_uuid, verbose=True):
        self.client = client
        self.write_uuid = write_uuid
        self.notify_uuid = notify_uuid
        self.buf = ""
        self.event = asyncio.Event()
        self.verbose = verbose
        self.monitoring = False

    def on_notify(self, _sender, data: bytearray):
        self.buf += data.decode("utf-8", errors="replace")
        self.event.set()

    async def start(self):
        await self.client.start_notify(self.notify_uuid, self.on_notify)
        await asyncio.sleep(0.2)

    async def stop(self):
        try:
            await self.client.stop_notify(self.notify_uuid)
        except Exception:
            pass

    async def _write(self, text: str):
        raw = text.encode("utf-8")
        for i in range(0, len(raw), 20):
            await self.client.write_gatt_char(self.write_uuid, raw[i:i + 20], response=False)
            await asyncio.sleep(0.01)

    async def send(self, cmd: str, timeout: float = 2.5) -> str:
        self.buf = ""
        self.event.clear()
        await self._write(cmd + "\r")
        try:
            await asyncio.wait_for(self._wait_prompt(), timeout)
        except asyncio.TimeoutError:
            return ""  # 超时：调用方按无响应处理；下一次 send 前会重新同步
        return self._take_prompt()

    async def _wait_prompt(self):
        while ">" not in self.buf:
            self.event.clear()
            await self.event.wait()

    def _take_prompt(self):
        idx = self.buf.find(">")
        resp = self.buf[:idx] if idx >= 0 else self.buf
        self.buf = self.buf[idx + 1:] if idx >= 0 else ""
        return resp.strip()

    async def resync(self):
        self.buf = ""
        await self._write("\r")
        try:
            await asyncio.wait_for(self._wait_prompt(), 0.8)
        except asyncio.TimeoutError:
            pass
        self.buf = ""

    async def send_ok(self, cmd: str, timeout: float = 1.5) -> str:
        """发送并容错（AT 配置指令常用，不因超时抛异常）。"""
        resp = await self.send(cmd, timeout)
        if resp == "":
            await self.resync()
        return resp

    async def init(self):
        await self.resync()
        for c in ["ATE0", "ATL0", "ATH0", "ATCAF1", "ATSH 7DF", "ATAR", "ATSP0"]:
            await self.send_ok(c, 1.2)
        ver = await self.send("ATI", 2.0)
        await self.send("0100", 12.0)  # 触发自动协议搜索
        dpn = (await self.send("ATDPN", 1.5)).strip().upper()
        proto = dpn[1:] if dpn.startswith("A") else dpn
        if proto and all(c in "0123456789ABCDEF" for c in proto) and len(proto) <= 2:
            await self.send_ok("ATSP" + proto)
        return ver, dpn

    async def monitor(self, can_id: str, seconds: float) -> str:
        raw_id = str(can_id).strip().upper()
        if raw_id in ("ALL", "*"):
            cid = None  # 不加 ATCRA，ATMA 捕获总线上所有 11bit 帧
        else:
            cid = "".join(c for c in raw_id if c in "0123456789ABCDEF")
            if len(cid) != 3:
                raise ValueError("CAN ID 需为 3 位十六进制，或 all")
        await self.send_ok("ATSP6")
        await self.send_ok("ATCAF0")
        await self.send_ok("ATH1")
        if cid:
            await self.send_ok("ATCRA" + cid)
        self.buf = ""
        self.event.clear()
        self.monitoring = True
        await self._write("ATMA")
        await asyncio.sleep(seconds)
        # ELM327 在 ATMA 后会先回一个 ">" 提示符再开始推帧，
        # 不能按 ">" 截断，也不能因为看到 ">" 就不发停止符。
        await self._write("x")  # 发任意字符停止监听
        try:
            await asyncio.wait_for(self._wait_prompt(), 1.5)
        except asyncio.TimeoutError:
            pass
        raw = self.buf
        self.monitoring = False
        await asyncio.sleep(0.15)
        self.buf = ""
        for c in ["ATCAF1", "ATH0", "ATSH 7DF", "ATAR", "ATSP6"]:
            await self.send_ok(c, 1.0)
        await self.send_ok("ATCRA", 0.5)  # 清除过滤器，避免影响后续命令
        return raw.replace(">", "").strip()


# --------------------------------------------------------------------------- #
# 解析
# --------------------------------------------------------------------------- #
def lines_of(raw: str):
    out = []
    for ln in raw.replace("\n", "\r").split("\r"):
        ln = ln.strip()
        if ln and ln != ">":
            out.append(ln)
    return out


def hex_bytes(raw: str):
    out, saw = [], False
    for ln in lines_of(raw):
        if len(ln) >= 2 and ln[1] == ":":
            ln = ln[2:].strip()
        toks = ln.replace(" ", "").replace("\t", "")
        if not toks or len(toks) % 2 or any(c not in "0123456789abcdefABCDEF" for c in toks):
            continue
        try:
            out += list(bytes.fromhex(toks))
            saw = True
        except ValueError:
            continue
    return out if saw else None


def parse_mode01(raw: str, want=None):
    """返回 {pid: data_bytes}。只做最基本的 Mode01 结构解析。"""
    b = hex_bytes(raw)
    if not b or b[0] != 0x41:
        return {}
    # 各 PID 数据长度（未收录的一律按“单 PID、1 字节”试探，够用即可）
    lens = {0x0C: 2, 0x10: 2, 0x1F: 2, 0x21: 2, 0x31: 2, 0x42: 2, 0x4D: 2, 0xA6: 4,
            0x00: 4, 0x20: 4, 0x40: 4, 0x60: 4, 0x80: 4, 0xA0: 4}
    res, i = {}, 1
    while i < len(b):
        pid = b[i]
        n = lens.get(pid, 1)
        if i + 1 + n > len(b):
            break
        res[pid] = b[i + 1:i + 1 + n]
        i += 1 + n
    return res


def parse_mask(raw: str, base: int):
    b = hex_bytes(raw)
    if not b or len(b) < 6 or b[0] != 0x41 or b[1] != base:
        return set()
    mask = int.from_bytes(bytes(b[2:6]), "big")
    return {base + 1 + i for i in range(32) if (mask >> (31 - i)) & 1 and base + 1 + i <= 0xFF}


def parse_vin(raw: str):
    b = hex_bytes(raw)
    if not b or len(b) < 4 or b[0] != 0x49 or b[1] != 0x02:
        return None
    s = "".join(chr(x) for x in b[3:] if 0x20 <= x <= 0x7E)
    s = "".join(ch for ch in s if ch.isalnum())
    return s[-17:] if len(s) >= 17 else (s or None)


def decode_pid(pid: int, d: bytes):
    try:
        if pid == 0x0C: return f"{(d[0] * 256 + d[1]) / 4:.0f} rpm"
        if pid == 0x0D: return f"{d[0]} km/h"
        if pid == 0x05: return f"{d[0] - 40} °C"
        if pid == 0x04: return f"{d[0] * 100 / 255:.0f} %"
        if pid == 0x11: return f"{d[0] * 100 / 255:.0f} %"
        if pid == 0x2F: return f"{d[0] * 100 / 255:.0f} %"
        if pid == 0x42: return f"{(d[0] * 256 + d[1]) / 1000:.1f} V"
        if pid == 0x46: return f"{d[0] - 40} °C"
        if pid == 0x5C: return f"{d[0] - 40} °C"
        if pid == 0x0F: return f"{d[0] - 40} °C"
        if pid == 0x33: return f"{d[0]} kPa"
        if pid == 0x49: return f"{d[0] * 100 / 255:.0f} %"
        if pid == 0x1F: return f"{d[0] * 256 + d[1]} s"
        if pid == 0xA6:
            v = (d[0] << 24 | d[1] << 16 | d[2] << 8 | d[3]) / 10
            return f"{v:.1f} km"
        if pid == 0x51: return f"type={d[0]}"
        return " ".join(f"{x:02X}" for x in d)
    except Exception:
        return " ".join(f"{x:02X}" for x in d)


def parse_frames(raw: str):
    frames = []
    for ln in lines_of(raw):
        toks = [t.strip(":") for t in ln.replace("\t", " ").split(" ") if t.strip()]
        if len(toks) < 3:
            continue
        fid = toks[0].upper()
        if len(fid) != 3 or any(c not in "0123456789ABCDEF" for c in fid):
            continue
        rest = toks[1:]
        if rest and rest[0] in ("8", "7", "6", "5", "4", "3", "2", "1", "0"):
            rest = rest[1:]
        data = []
        for t in rest:
            if len(t) == 2 and all(c in "0123456789abcdefABCDEF" for c in t):
                data.append(int(t, 16))
        if data:
            frames.append((fid, data))
    return frames


def summarize_frames(frames):
    if not frames:
        return "没有捕获到该 ID 的帧。"
    m = max(len(d) for _, d in frames)
    out = [f"帧数 {len(frames)}，数据长度上限 {m} 字节", "字节位  取值数  最小~最大"]
    for i in range(m):
        vals = [d[i] for _, d in frames if i < len(d)]
        out.append("  D%d     %2d    0x%02X~0x%02X%s" % (i, len(set(vals)), min(vals), max(vals),
                                                        "   <-- 变化" if len(set(vals)) > 1 else ""))
    return "\n".join(out)


# --------------------------------------------------------------------------- #
# 探测流程
# --------------------------------------------------------------------------- #
async def pick_adapter(args):
    if args.address:
        return args.address, None
    print("[scan] 扫描 BLE 设备（8 秒）…")
    found = await BleakScanner.discover(timeout=8.0)
    want = (args.name or "").lower()
    cands = []
    for d in found:
        nm = (d.name or "")
        score = 0
        low = nm.lower()
        if "ios-vlink" in low: score += 100
        if "android-vlink" in low: score += 80
        if "vlink" in low or "vgate" in low: score += 50
        if want and want in low: score += 60
        print("   %-34s %-20s %s dBm%s" % (nm or "(无名)", d.address, getattr(d, "rssi", "?"),
                                          "  <-- 候选" if score >= 50 else ""))
        if score >= 50:
            cands.append((score, d))
    if not cands:
        raise SystemExit("没找到 Vgate / IOS-Vlink。确认适配器已插 OBD 口、车辆已上电（ON）、Windows 蓝牙已打开。")
    cands.sort(key=lambda x: -x[0])
    d = cands[0][1]
    print(f"[pick] {d.name} ({d.address})")
    return d.address, d


GATT_PREF = [
    ("00002af1-0000-1000-8000-00805f9b34fb", "00002af0-0000-1000-8000-00805f9b34fb"),  # iCar Pro 2S: 18F0/2AF0/2AF1
    ("0000fff2-0000-1000-8000-00805f9b34fb", "0000fff1-0000-1000-8000-00805f9b34fb"),  # 通用 Vgate FFF0
    ("0000ffe1-0000-1000-8000-00805f9b34fb", "0000ffe1-0000-1000-8000-00805f9b34fb"),  # 老 iCar Pro FFE0/FFE1
]


async def resolve_gatt(client):
    write_u = notify_u = None
    dump = []
    for s in client.services:
        for c in s.characteristics:
            props = {p.lower() for p in c.properties}
            dump.append(f"    service {s.uuid}  char {c.uuid}  [{', '.join(c.properties)}]")
            if "write-without-response" in props or "write" in props:
                if write_u is None or str(c.uuid).lower() in [p[0] for p in GATT_PREF]:
                    write_u = c.uuid
            if "notify" in props or "indicate" in props:
                if notify_u is None or str(c.uuid).lower() in [p[1] for p in GATT_PREF]:
                    notify_u = c.uuid
    # 优先精确对
    uuids = {str(c.uuid).lower(): c.uuid for s in client.services for c in s.characteristics}
    for w, n in GATT_PREF:
        if w in uuids and n in uuids:
            write_u, notify_u = uuids[w], uuids[n]
            break
    return write_u, notify_u, dump


async def run_report(args):
    addr, dev = await pick_adapter(args)
    report = []
    def log(line=""):
        print(line)
        report.append(line)

    log("=" * 72)
    log("Vgate iCar Pro 2S 探测报告  " + dt.datetime.now().strftime("%Y-%m-%d %H:%M:%S"))
    log("=" * 72)

    async with BleakClient(addr, timeout=20.0) as client:
        log(f"[connect] {addr} connected={client.is_connected}")
        w, n, dump = await resolve_gatt(client)
        log("[gatt]")
        for line in dump:
            log(line)
        if not w or not n:
            raise SystemExit("没有找到可写/可通知的 GATT 特征，无法作为 ELM327 通信。")
        log(f"[gatt] write={w}  notify={n}")

        elm = Elm(client, w, n)
        await elm.start()
        try:
            ver, dpn = await elm.init()
            log(f"\n[adapter] ATI: {lines_of(ver)}   ATDPN: {dpn}")

            info = {}
            for cmd in ["ATRV", "ATDP"]:
                info[cmd] = " | ".join(lines_of(await elm.send(cmd, 2.0)))
                log(f"[info] {cmd}: {info[cmd]}")

            vin_raw = await elm.send(VIN_CMD, 5.0)
            vin = parse_vin(vin_raw)
            log(f"[vin] {vin or '未读到'}   raw={lines_of(vin_raw)}")

            # --- 支持位图 + PID 实测 ---
            supported = set()
            for base in [0x00, 0x20, 0x40, 0x60, 0x80, 0xA0]:
                raw = await elm.send("01%02X" % base, 1.5)
                supported |= parse_mask(raw, base)
                log(f"[mask] 01{base:02X} -> {len(parse_mask(raw, base))} 个 PID 位")
            pids = sorted(p for p in supported if p not in MASK_PIDS)
            log(f"[pid] 共支持 {len(pids)} 项：" + " ".join("%02X" % p for p in pids))

            log("\n[PID 实测]")
            for pid in pids:
                raw = await elm.send("01%02X" % pid, 1.2)
                d = parse_mode01(raw).get(pid)
                name, unit = PID_NAMES.get(pid, ("未收录", ""))
                if d:
                    log("  01%02X  %-10s  %-16s  raw=[%s]" % (pid, name, decode_pid(pid, d), " ".join(lines_of(raw))))
                else:
                    log("  01%02X  %-10s  无数据/不支持      raw=[%s]" % (pid, name, " ".join(lines_of(raw))))

            # --- UDS 只读探测 ---
            log("\n[UDS 只读探测 22 F1 87]")
            await elm.send_ok("ATSP6")
            await elm.send_ok("ATH1")
            await elm.send_ok("ATCAF1")
            await elm.send_ok("ATST 32")
            await elm.send_ok("ATSH 7DF")
            await elm.send_ok("ATAR")
            for _ in range(2):
                raw = await elm.send("22F187", 1.5)
                log("  广播 7DF: " + " | ".join(lines_of(raw)) if lines_of(raw) else "  广播 7DF: 无应答")
            for tx, rx in UDS_CANDIDATES:
                await elm.send_ok(f"ATSH {tx}", 0.8)
                await elm.send_ok(f"ATCRA {rx}", 0.8)
                raw = await elm.send("22F187", 1.3)
                ls = lines_of(raw)
                log("  %s->%s: %s" % (tx, rx, " | ".join(ls) if ls else "无应答"))
            for c in ["ATH0", "ATSH 7DF", "ATAR", "ATST 32"]:
                await elm.send_ok(c, 0.8)

            # --- 可选 CAN 监听 ---
            if args.monitor:
                log("\n[CAN 监听]")
                for item in args.monitor.split(","):
                    parts = item.split(":")
                    cid = parts[0].strip()
                    secs = float(parts[1]) if len(parts) > 1 else 5.0
                    log(f"--- 监听 0x{cid} {secs:.0f} 秒（预置提示：转向灯候选 366/65A；ACC 122/30C/12B；挡位 0AD/128/394）---")
                    raw = await elm.monitor(cid, secs)
                    frames = parse_frames(raw)
                    log(summarize_frames(frames))
                    log("原始帧（最多 80 行）:")
                    for ln in lines_of(raw)[:80]:
                        log("   " + ln)
        finally:
            await elm.stop()

    out = os.path.join(os.getcwd(), "vgate_probe_report_" + dt.datetime.now().strftime("%Y%m%d_%H%M%S") + ".txt")
    with open(out, "w", encoding="utf-8") as f:
        f.write("\n".join(report) + "\n")
    print("\n报告已保存:", out)


async def run_scan(_args):
    print("扫描 BLE 设备（8 秒）…")
    found = await BleakScanner.discover(timeout=8.0)
    # 新版 bleak 的 BLEDevice 不再保证有 rssi 属性（Windows 后端常见），用 getattr 兜底
    for d in sorted(found, key=lambda x: -(getattr(x, "rssi", None) or -999)):
        print("  %-36s %-20s %s dBm" % (d.name or "(无名)", d.address, getattr(d, "rssi", "?")))


async def run_monitor(args):
    addr, _ = await pick_adapter(args)
    async with BleakClient(addr, timeout=20.0) as client:
        w, n, _ = await resolve_gatt(client)
        elm = Elm(client, w, n)
        await elm.start()
        try:
            await elm.init()
            raw = await elm.monitor(args.can_id, args.seconds)
            frames = parse_frames(raw)
            if str(args.can_id).strip().upper() in ("ALL", "*"):
                counts: dict[str, int] = {}
                for fid, _ in frames:
                    counts[fid] = counts.get(fid, 0) + 1
                print("按 ID 统计（帧数，降序）:")
                for fid in sorted(counts, key=lambda k: -counts[k]):
                    print("  0x%s  %d 帧" % (fid, counts[fid]))
            print(summarize_frames(frames))
            print("--- raw ---")
            print(raw)
        finally:
            await elm.stop()


def main():
    ap = argparse.ArgumentParser(description="Vgate iCar Pro 2S BLE 实车探测（只读）")
    sub = ap.add_subparsers(dest="cmd", required=True)

    def common(p, default_name=None):
        p.add_argument("--name", default=default_name, help="设备名包含的字符串（默认匹配 IOS-Vlink / vlink）")
        p.add_argument("--address", default=None, help="直接指定 BLE 地址/UUID，跳过扫描")

    p_scan = sub.add_parser("scan", help="只扫描不连接")
    p_scan.set_defaults(func=run_scan)

    p_rep = sub.add_parser("report", help="连上后跑完整只读探测并保存报告")
    common(p_rep)
    p_rep.add_argument("--monitor", default=None, help="附带 CAN 监听，格式 ID:秒,ID:秒，例如 366:6,65A:6")
    p_rep.set_defaults(func=run_report)

    p_mon = sub.add_parser("monitor", help="只监听某个 CAN ID")
    common(p_mon)
    p_mon.add_argument("can_id", help="3 位十六进制 CAN ID（例如 366），或 all 捕获总线上所有帧")
    p_mon.add_argument("seconds", nargs="?", type=float, default=5.0)
    p_mon.set_defaults(func=run_monitor)

    args = ap.parse_args()
    try:
        asyncio.run(args.func(args))
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
