#!/usr/bin/env python3
# Cuts classic Onkey into the pieces the skin builder starts from: his body without eyes or arms,
# the hair tuft, each eye, each hand (only past the wrist) and each arm drawn straight from shoulder
# to wrist. Writes them to Assets/SkinBuilder/Classic/.
#   python3 Assets/SkinBuilder/make-pieces.py
import os
from PIL import Image, ImageDraw
HERE = os.path.dirname(os.path.abspath(__file__))
ONKEY = os.path.join(HERE, '..', 'Onkey.png')

def muzzle(p):
    r, g, b, a = p
    return r > 200 and g > 140 and b < 170 and r - b > 80

def skinlike(p):
    r, g, b, a = p
    return r > 110 and r - b > 60 and not muzzle(p)

def dark(p):
    return p[3] > 100 and max(p[:3]) < 90

src = Image.open(ONKEY).convert('RGBA')
sp = src.load()
W, H = src.size
EYES = [(757, 525, 82, 72), (1058, 511, 80, 72)]

# 1. The body: paint the eyes over with his skin, then redraw the muzzle's top outline they hid.
body = src.copy()
bp = body.load()
for cx, cy, rx, ry in EYES:
    for y in range(cy - ry, cy + ry + 1):
        for x in range(cx - rx, cx + rx + 1):
            if ((x - cx) / rx) ** 2 + ((y - cy) / ry) ** 2 <= 1 and not muzzle(bp[x, y]):
                bp[x, y] = (163, 84, 49, 255)
pts = []
for x in range(648, 1145):
    for y in range(540, 660):
        if muzzle(bp[x, y]):
            pts.append((x, y))
            break
ys = [p[1] for p in pts]
sm = [sum(ys[max(0, i - 8):i + 9]) / len(ys[max(0, i - 8):i + 9]) for i in range(len(ys))]
big = Image.new('RGBA', (W * 4, H * 4))
ImageDraw.Draw(big).line([(x * 4, (y - 2.5) * 4) for (x, _), y in zip(pts, sm)], fill=(24, 9, 4, 255), width=24, joint='curve')
body.alpha_composite(big.resize((W, H), Image.LANCZOS))
bp = body.load()

# 2. The hair tuft: everything above his head outline, plus the stubs where it met the outline.
hair = Image.new('RGBA', (W, H))
hp = hair.load()
for x in range(730, 980):
    y = 260
    while y > 0 and not dark(bp[x, y]):
        y -= 1
    edge = y
    while y > 0 and dark(bp[x, y]):
        y -= 1
    for yy in range(0, y + 1):
        if bp[x, yy][3] > 0:
            hp[x, yy] = bp[x, yy]
            bp[x, yy] = (0, 0, 0, 0)
    for yy in range(0, edge - 7):
        if bp[x, yy][3] > 0:
            if hp[x, yy][3] == 0:
                hp[x, yy] = bp[x, yy]
            bp[x, yy] = (0, 0, 0, 0)

# 3. Cut away where the app draws his arms.
m = Image.new('L', (W, H), 0)
d = ImageDraw.Draw(m)
d.polygon([(0, 600), (380, 600), (380, 703), (606, 703), (606, 887), (0, 887)], fill=255)
d.polygon([(1774, 600), (1394, 600), (1394, 713), (1150, 713), (1150, 887), (1774, 887)], fill=255)
body.paste((0, 0, 0, 0), mask=m)

OUT = os.path.join(HERE, 'Classic')
os.makedirs(OUT, exist_ok=True)
def keep(name, im):
    im.save(os.path.join(OUT, name + '.png'), optimize=True)

keep('body', body.crop(body.getbbox()))
keep('hair', hair.crop(hair.getbbox()))
print('body', body.getbbox(), 'hair', hair.getbbox())

# 4. The eyes as drawn, without the skin round them.
for i, (cx, cy, rx, ry) in enumerate(EYES):
    e = Image.new('RGBA', (2 * rx + 1, 2 * ry + 1))
    ep = e.load()
    for y in range(cy - ry, cy + ry + 1):
        for x in range(cx - rx, cx + rx + 1):
            if ((x - cx) / rx) ** 2 + ((y - cy) / ry) ** 2 <= 1:
                p = sp[x, y]
                if not muzzle(p) and not skinlike(p):
                    ep[x - cx + rx, y - cy + ry] = p
    bb = e.getbbox()
    print('eye', i, 'centre', cx - rx + bb[0] + (bb[2] - bb[0]) / 2, cy - ry + bb[1] + (bb[3] - bb[1]) / 2)
    keep('eye%d' % i, e.crop(bb))

# 5. The hands: each hand box, only past the wrist.
def hand(box, x0, x1):
    h = src.crop(box)
    hm = Image.new('L', h.size, 0)
    ImageDraw.Draw(hm).rectangle([x0 - box[0], 0, x1 - box[0] - 1, h.size[1]], fill=255)
    r = Image.new('RGBA', h.size)
    r.paste(h, mask=hm)
    return r
keep('handL', hand((0, 600, 262, 887), 0, 250))
keep('handR', hand((1518, 600, 1774, 887), 1530, 1774))

# 6. The arms, straight from the root inside his body to the wrist, 90 px tall and centred on the
# arm's middle. Both are stored shoulder on the left, so the left arm is mirrored.
keep('armL', src.crop((250, 760, 640, 850)).transpose(Image.FLIP_LEFT_RIGHT))
keep('armR', src.crop((1134, 759, 1530, 849)))
print('wrote', sorted(os.listdir(OUT)))
