"""Build the project's icon and GitHub images from the generated master. usage: make_assets.py master.png fontdir outdir"""
import sys
from PIL import Image, ImageDraw, ImageFilter, ImageFont
master, fonts, out = sys.argv[1], sys.argv[2], sys.argv[3]
src = Image.open(master).convert("RGBA")

# The icon: the tile's inside, on Apple's icon grid (an 824 px rounded square in a 1024 px canvas), corners transparent.
S, BODY, OFF, R, SS = 1024, 824, 100, 185, 4
art = src.crop((68, 68, 964, 964)).resize((BODY, BODY), Image.LANCZOS)
mask = Image.new("L", (BODY * SS, BODY * SS), 0)
ImageDraw.Draw(mask).rounded_rectangle((0, 0, BODY * SS - 1, BODY * SS - 1), R * SS, fill=255)
mask = mask.resize((BODY, BODY), Image.LANCZOS)
shadow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
sm = Image.new("L", (S, S), 0); sm.paste(mask, (OFF, OFF + 12))
shadow.putalpha(sm.point(lambda a: a * 0.35).filter(ImageFilter.GaussianBlur(22)))
icon = shadow.copy()
body = art.copy(); body.putalpha(mask)
icon.alpha_composite(body, (OFF, OFF))
icon.save(f"{out}/logo.png", optimize=True)

# GitHub social preview, 1280x640: the icon and the name on the tile's own dark grey.
W, H = 1280, 640
bg = Image.new("RGBA", (W, H), (30, 30, 31, 255))
glow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
ImageDraw.Draw(glow).ellipse((60, 60, 580, 580), fill=(214, 170, 80, 46))
bg.alpha_composite(glow.filter(ImageFilter.GaussianBlur(90)))
bg.alpha_composite(icon.resize((440, 440), Image.LANCZOS), (100, 100))
d = ImageDraw.Draw(bg)
title = ImageFont.truetype(f"{fonts}/InterDisplay-Bold.ttf", 76)
sub = ImageFont.truetype(f"{fonts}/Inter-Medium.ttf", 28)
small = ImageFont.truetype(f"{fonts}/Inter-Regular.ttf", 26)
d.text((600, 196), "PoE2 Mac", font=title, fill=(242, 238, 230))
d.text((600, 280), "Controller", font=title, fill=(226, 190, 106))
d.text((602, 392), "Native controller support for Path of Exile 2", font=sub, fill=(200, 198, 194))
d.text((602, 432), "on macOS, through Steam Input, with rumble.", font=sub, fill=(200, 198, 194))
d.text((602, 506), "Unofficial · open source", font=small, fill=(140, 138, 134))
bg.convert("RGB").save(f"{out}/social-preview.png", optimize=True)
print("ok")
