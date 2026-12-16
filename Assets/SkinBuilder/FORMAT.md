# Onkey skin builder

The skin builder is a window inside Onkey (Look > Skin > Build one) where you put Onkey together
from pictures: his body, hair and other extras, each eye, each hand and each arm are separate PNGs
that you drag, resize and turn, while a live Onkey beside them walks, climbs and dangles in the
skin. Mac: `Mac/Sources/SkinBuilder.swift`, file format in `Mac/Sources/SkinFile.swift`.

`Classic/` holds classic Onkey cut into those pieces, which the builder starts from. Rebuild them
from `Assets/Onkey.png` with:

    python3 Assets/SkinBuilder/make-pieces.py

Arm pictures are drawn straight, shoulder on the left, wrist on the right, top side up. The
right arm's picture is drawn as it is; the left arm's is mirrored. As he moves, each picture is cut
into 24 strips from shoulder to wrist and each strip is laid along its stretch of the rig's arm
line (`ArmGeometry.centerline`), turned to follow it, so the picture bends with the arm. Hands are
separate pictures inside the hand boxes and turn at the wrist, as before.

## The saved file

A built skin is one 1774 x 887 PNG, the same shape as a skin drawn on the template, so older
Onkeys can still wear it (with classic arms). Every piece but the arms is flattened into it.

It also carries a `tEXt` chunk with the keyword `onkey-skin`, holding JSON:

```json
{
  "onkeySkin": 1,
  "name": "My Onkey",
  "eyes": [{"x": 758, "y": 527, "radius": 82}, {"x": 1059, "y": 513, "radius": 79}],
  "lidColor": null,
  "mouth": {"on": true, "x": 900, "y": 696, "width": 120, "angle": 0},
  "arms": {"fill": "#a45531", "ink": "#180904", "mark": "#732805",
           "pictures": ["<base64 PNG>", "<base64 PNG>"], "thickness": [90, 90]},
  "recipe": {}
}
```

- `eyes`: where each pupil is found (flood-fill seed) and how far out to look, in place of the
  fixed seeds (753,525) and (1056,512) and radius 75. The eye's inside is looked for to `radius + 10`.
- `lidColor`: the eyelid colour; null means the forehead 120 px above the left eye.
- `mouth`: `on` false means no mouth opens. Otherwise the classic mouth (top middle at 900,696)
  is moved to `x`,`y`, scaled by `width / 120` and turned by `angle` radians.
- `arms`: colours for drawn arms. `pictures` (optional; either may be null) are arm pictures as
  above, drawn `thickness` sprite pixels tall.
- `recipe`: the builder's pieces, so the skin opens in the builder again. Onkey ignores it.

A PNG without the chunk is a template skin and keeps the old defaults.
