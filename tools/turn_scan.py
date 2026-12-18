#!/usr/bin/env python3
"""转向灯/状态位差分扫描：对仪表714有应答DID各连读多轮，
输出每个DID出现过的值集合。含闪烁状态位的DID会出现2个值交替。
用法: turn_scan.py [--address XX] [--label 基线|左转|右转] [--rounds 6]
"""
import argparse, asyncio, collections
from bleak import BleakClient
import vgate_probe as vp

# 仪表714本车实测有应答的27个DID
DIDS = ['2201','2203','220C','2216','2217','2232','2233','2234','2236',
        '2238','2239','223A','223B','223C','2243','2244','2245','2246',
        '2247','2248','224A','224B','224D','225E','225F','1001','F190']

async def run(args):
    async with BleakClient(args.address, timeout=20) as c:
        w, n, _ = await vp.resolve_gatt(c)
        e = vp.Elm(c, w, n, verbose=False)
        await e.start(); await e.init()
        for x in ['ATSP6', 'ATH1', 'ATCAF1', 'ATST 8']:
            await e.send_ok(x)
        await e.send_ok('ATSH 714', 0.3); await e.send_ok('ATCRA 77E', 0.3)
        result = {}
        for did in DIDS:
            vals = collections.Counter()
            for _ in range(args.rounds):
                raw = await e.send('22' + did, 0.25)
                vals[' '.join(vp.lines_of(raw))] += 1
            result[did] = dict(vals)
        await e.send_ok('ATCRA'); await e.send_ok('ATSH 7DF'); await e.stop()

    print('=== %s (每DID %d轮) ===' % (args.label, args.rounds))
    for did in DIDS:
        # 只打印出现过>1种值的DID，或值含非零状态位的，减少噪音
        vs = result[did]
        multi = len(vs) > 1
        flag = ' <<<' if multi else ''
        print('%s (%d种): %s%s' % (did, len(vs),
              ' | '.join('%s x%d' % (k, v) for k, v in vs.items()), flag))

if __name__ == '__main__':
    ap = argparse.ArgumentParser()
    ap.add_argument('--address', default='41:42:86:9B:88:BF')
    ap.add_argument('--label', default='基线')
    ap.add_argument('--rounds', type=int, default=6)
    asyncio.run(run(ap.parse_args()))
