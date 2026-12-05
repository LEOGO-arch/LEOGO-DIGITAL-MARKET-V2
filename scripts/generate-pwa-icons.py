from pathlib import Path
from PIL import Image, ImageOps

root = Path(__file__).resolve().parents[1] / "assets/images"
source = ImageOps.exif_transpose(Image.open(root / "leogo-official-logo.jpg")).convert("RGB")
# Preserve the official bag/rider and wordmark; omit the tiny service legend.
art = source.crop((round(source.width*.055), round(source.height*.105), round(source.width*.955), round(source.height*.655)))
for name, size, safe in [
    ("leogo-icon-192.png", 192, .88),
    ("leogo-icon-512.png", 512, .88),
    ("leogo-maskable-512.png", 512, .65),
    ("leogo-apple-180.png", 180, .88),
]:
    canvas = Image.new("RGB", (size, size), "white")
    fitted = ImageOps.contain(art, (round(size*safe), round(size*safe)), Image.Resampling.LANCZOS)
    canvas.paste(fitted, ((size-fitted.width)//2, (size-fitted.height)//2))
    canvas.save(root / name, "PNG", optimize=True)
    with Image.open(root / name) as check:
        assert check.size == (size, size) and check.format == "PNG"
    print(name, size)
