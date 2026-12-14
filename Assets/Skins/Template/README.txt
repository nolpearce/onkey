DRAWING A SKIN FOR ONKEY

1. Open skin-start.png (1774 x 887) in your drawing app. It has his arms and hands.
2. Put skin-guides.png on a layer above it, with skin-preview.png as a reference.
3. Draw the costume on a new layer between them. Anything above the green dashed line is free:
   head, ears, hat, stem, whatever you like, except the two crossed-out red strips beside his hands
   (left of x 380 and right of x 1394, just above the line), which the app cuts away.
4. The app needs a few things to stay put so his eyes and arms still move:
   - Eyes: a solid black pupil over each blue +, with white all the way round it, and a coloured
     (not white or grey) edge round the white. The pupils move to follow the mouse; the white stays.
   - Below the green dashed line, keep his body between the two green upright lines. It has to cover
     the red boxes, where his arms join under him.
   - Arms: the app draws them in brown, so leave them be. You can redraw the hands inside the purple
     boxes, joining the arm at the dashed wrist line.
5. Hide the guides and export the whole canvas as a PNG with a transparent background.
   The file's name becomes the skin's name.
6. In Onkey's settings, open the Look tab and choose Add next to Skin, then pick your PNG.
   If Onkey can't find his eyes in it, it says so there; check step 4 and try again.
   Remove (tap it twice) takes a skin of your own away again.

For developers: python3 Assets/Skins/check-skin.py your-skin.png checks a drawing from the command line.
