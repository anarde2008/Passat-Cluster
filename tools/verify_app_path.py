"""对比 APP 当前 0.25s 超时 vs 探测脚本 0.6s 超时，复刻 APP 的 readMulti + parseUDSData。
一次连接内跑两遍 22 2AB4，验证：
  1) 0.25s 超时会不会让 ATFC 流控没配好 -> 多帧读不到
  2) APP 的 parseUDSData 能否解析出 38km（偏移 d[2]/d[3]）
"""
import asyncio
import datetime
from bleak import BleakClient
import vgate_probe as vp

TX, RX, DID = "710", "77A", "2AB4"


def parse_like_app(raw, did):
    """逐行复刻 Swift ELMResponseParser.parseUDSData。"""
    d0, d1 = int(did[:2], 16), int(did[2:], 16)
    if "NO DATA" in raw.upper():
        return None
    payload = []
    for line in raw.replace(">", "").split("\r"):
        body = line.strip()
        if len(body) >= 2 and body[1] == ":":
            body = body[2:].strip()
        toks = body.replace("\t", " ").split(" ")
        bs = []
        for t in toks:
            if len(t) == 2:
                try:
                    bs.append(int(t, 16))
                except ValueError:
                    pass
        if not bs:
            continue
        if (bs[0] & 0xF0) == 0x10:
            payload += bs[2:]
        elif (bs[0] & 0xF0) == 0x20:
            payload += bs[1:]
        elif 0x62 in bs:
            i = bs.index(0x62)
            payload += bs[i:]
    for i, b in enumerate(payload):
        if b == 0x62 and i + 2 < len(payload) and payload[i + 1] == d0 and payload[i + 2] == d1 and len(payload) > i + 3:
            return payload[i + 3:]
    return None


async def app_read_multi(elm, at_timeout):
    """复刻 Swift VendorTelemetryService.readMulti。"""
    for cmd in ["ATST FF", "ATAT 0", "ATFC SH " + TX, "ATFC SD 30 00 00", "ATFC SM 1",
                "ATSH " + TX, "ATCRA " + RX]:
        await elm.send_ok(cmd, at_timeout)
    elm.buf = ""
    elm.event.clear()
    await elm._write("22" + DID + "\r")
    await asyncio.sleep(2.5)
    raw = elm.buf
    for cmd in ["ATFC SM 0", "ATST 20", "ATAT 1"]:
        await elm.send_ok(cmd, at_timeout)
    return raw


async def run():
    lines = ["APP 多帧时序验证 %s" % datetime.datetime.now().isoformat(timespec="seconds")]
    async with BleakClient("41:42:86:9B:88:BF", timeout=20.0) as client:
        w, n, _ = await vp.resolve_gatt(client)
        elm = vp.Elm(client, w, n, verbose=False)
        await elm.start()
        await elm.init()
        for cmd in ["ATSP6", "ATH1", "ATCAF1", "ATST 32"]:
            await elm.send_ok(cmd, 0.6)

        for label, t in [("APP当前 0.25s", 0.25), ("探测脚本 0.6s", 0.6)]:
            await elm.resync()
            raw = await app_read_multi(elm, t)
            data = parse_like_app(raw, DID)
            km = (data[2] * 256 + data[3]) if (data and len(data) >= 4) else None
            print("=" * 80)
            print("%s 原始响应:" % label)
            print(raw.replace("\r", " | "))
            print("  APP 解析数据字节:", " ".join("%02X" % b for b in data) if data else "None")
            print("  APP 算出的续航 d[2:3]:", km, "km")
            lines.append("%s -> data=%s km=%s" % (
                label, " ".join("%02X" % b for b in data) if data else "None", km))
        await elm.stop()
    out = "app_path_verify_%s.txt" % datetime.datetime.now().strftime("%Y%m%d_%H%M%S")
    with open(out, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
    print("报告:", out)


if __name__ == "__main__":
    asyncio.run(run())
