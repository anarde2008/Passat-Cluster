"""生成 1024x1024 的 App 图标（深色转速表风格）。
用法：python gen_icon.py [输出路径]
依赖：Pillow
"""
import math
import os
import sys

from PIL import Image, ImageDraw, ImageFont

OUT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(
    os.path.dirname(__file__), "..", "PassatCluster", "Resources",
    "Assets.xcassets", "AppIcon.appiconset", "AppIcon-1024.png")

S = 2048  # 先画 2 倍再缩小，边缘更干净
img = Image.new("RGB", (S, S), (0, 0, 0))
d = ImageDraw.Draw(img)
C = S // 2


def radial_bg():
    px = img.load()
    for y in range(0, S, 4):
        for x in range(0, S, 4):
            dist = math.hypot(x - C, y - C) / (S * 0.70)
            v = int(max(0, 26 * (1 - min(dist, 1.0)) ** 1.6))
            for yy in range(y, min(y + 4, S)):
                for xx in range(x, min(x + 4, S)):
                    px[xx, yy] = (v, v, v + 2)


def font(size, bold=True):
    for name in (["bahnschrift.ttf", "arialbd.ttf"] if bold else ["bahnschrift.ttf", "arial.ttf"]):
        p = os.path.join("C:/Windows/Fonts", name)
        if os.path.exists(p):
            try:
                return ImageFont.truetype(p, size)
            except Exception:
                pass
    return ImageFont.load_default()


def polar(r, deg):
    a = math.radians(deg)
    return (C + math.cos(a) * r, C + math.sin(a) * r)


radial_bg()

R = 880
# 外圈银环
for i, (dr, w, col) in enumerate([(0, 34, (196, 200, 208)), (0, 14, (240, 242, 246)), (0, 4, (120, 124, 132))]):
    d.ellipse([C - R + dr - w // 2, C - R + dr - w // 2, C + R + dr + w // 2, C + R + dr + w // 2], outline=col, width=w)

# 刻度弧
arc_r = 760
d.arc([C - arc_r, C - arc_r, C + arc_r, C + arc_r], start=135, end=405, fill=(70, 74, 82), width=10)
# 红区（6000-8000 rpm）
d.arc([C - arc_r, C - arc_r, C + arc_r, C + arc_r], start=135 + 270 * 0.75, end=405, fill=(238, 38, 46), width=46)

# 刻度与数字
f_num = font(150)
for i in range(17):
    deg = 135 + 270 * i / 16
    major = i % 2 == 0
    r0 = 880
    r1 = 800 if major else 836
    d.line([polar(r0, deg), polar(r1, deg)], fill=(245, 245, 250) if major else (150, 154, 162), width=16 if major else 8)
for i in range(9):
    deg = 135 + 270 * i / 8
    x, y = polar(620, deg)
    col = (255, 118, 110) if i * 1000 >= 6000 else (250, 250, 252)
    d.text((x, y), str(i), font=f_num, fill=col, anchor="mm")

# 中央圆盘
D = 500
d.ellipse([C - D, C - D, C + D, C + D], fill=(7, 8, 10), outline=(196, 200, 208), width=26)
d.ellipse([C - D + 34, C - D + 34, C + D - 34, C + D - 34], outline=(40, 42, 48), width=4)

# 指针（约 1000 rpm）
needle_deg = 135 + 270 * (1000 / 8000)
tip = polar(850, needle_deg)
base1 = polar(D - 10, needle_deg + 2.2)
base2 = polar(D - 10, needle_deg - 2.2)
d.polygon([tip, base1, base2], fill=(242, 56, 48))

# 文字
d.text((C, C - 270), "km/h", font=font(72, False), fill=(150, 154, 162), anchor="mm")
d.text((C, C - 30), "0", font=font(420), fill=(255, 255, 255), anchor="mm")
d.text((C, C + 205), "D2", font=font(135), fill=(240, 242, 246), anchor="mm")

img = img.resize((1024, 1024), Image.LANCZOS)
os.makedirs(os.path.dirname(os.path.abspath(OUT)), exist_ok=True)
img.save(OUT)
print("saved", os.path.abspath(OUT))
