# Onkey skin builder

`index.html` is a skin builder that runs in any browser (open the file, no server needed).
You import a PNG for each piece of Onkey (body, hair and other extras, each eye, the mouth's
closed and open looks, each hand), drag, resize and rotate them, pick arm and eyelid colours,
and watch a live Onkey blink, follow the mouse, talk and walk. It checks the skin with the
same rules the app uses and saves it as one PNG.

Edit `builder.html`, then rebuild `index.html` with:

    python3 Assets/SkinBuilder/make-builder.py

That script cuts classic Onkey (`Assets/Onkey.png`) into the starting pieces and embeds them.

## The saved file

`<name>.onkey.png` is a normal 1774 x 887 skin sprite, the same as one drawn on the template,
so a loader that only knows template skins still shows it. The builder flattens every piece
into it: body, eyes, the mouth's closed picture, extras and the hands inside their hand boxes.

On top of that it carries a `tEXt` chunk with the keyword `onkey-skin`, holding ASCII JSON:

```json
{
  "onkeySkin": 1,
  "name": "My Onkey",
  "eyes": [{"x": 758, "y": 527, "radius": 82}, {"x": 1059, "y": 513, "radius": 79}],
  "lidColor": "#a35531",
  "mouth": {"on": true, "x": 900, "y": 696, "width": 120, "angle": 0, "open": null},
  "arms": {"fill": "#a45531", "ink": "#180904", "mark": "#732805"},
  "body": {"left": 606, "right": 1150},
  "builder": {"state": {}, "images": {}}
}
```

What the app should do with it (not wired up yet; the custom-skins branch is where it goes):

- `eyes`: flood-fill seeds for the left and right pupils, replacing the fixed
  `EyeSeeds` (753,525) and (1056,512). `radius` replaces the pupil flood radius of 75;
  the eye-interior flood uses `radius + 10` (today 85).
- `lidColor`: the eyelid colour, replacing the `LidSample` average.
- `mouth`: `on` false means no mouth opens (like `Skin.Mouth = false`). Otherwise
  `Features.DrawMouth` draws at (`x`, `y`) instead of (900, 696), scaled by `width / 120`
  and turned by `angle` radians. If `open` is a PNG data URL, draw that picture instead of
  the cartoon mouth: width `width * 1.2`, centred on `x`, top edge on `y`, its height
  multiplied by how open the mouth is.
- `arms`: replace `ArmColor`, `InkColor` and `MarkColor` in the renderers.
- `body`: `BodyLeft` / `BodyRight` for the arm cuts.
- `builder`: everything the builder needs to reopen the skin for editing (piece layout and
  the original piece PNGs). The app ignores it.

A PNG without the chunk is a template skin and keeps today's defaults.
