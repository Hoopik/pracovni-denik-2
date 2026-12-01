from pathlib import Path
from PIL import Image, ImageOps

source = Image.open("image.png").convert("RGB")
icon = ImageOps.fit(source, (1024, 1024), method=Image.Resampling.LANCZOS)
def save(path, size):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    icon.resize((size, size), Image.Resampling.LANCZOS).save(path)

for density, size in {"mdpi":48,"hdpi":72,"xhdpi":96,"xxhdpi":144,"xxxhdpi":192}.items():
    path = Path("android/app/src/main/res") / ("mipmap-" + density) / "ic_launcher.png"
    if path.exists():
        save(path, size)

import json
catalog = Path("ios/Runner/Assets.xcassets/AppIcon.appiconset")
if (catalog / "Contents.json").exists():
    for item in json.loads((catalog / "Contents.json").read_text())["images"]:
        if "filename" in item:
            size = round(float(item["size"].split("x")[0]) * float(item.get("scale","1x").rstrip("x")))
            save(catalog / item["filename"], size)

if Path("web").exists():
    save("web/favicon.png", 32)
    for name in ("Icon", "Icon-maskable"):
        for size in (192,512):
            save(f"web/icons/{name}-{size}.png",size)
    save("web/apple-touch-icon.png",180)
    index = Path("web/index.html")
    html = index.read_text(encoding="utf-8")
    html = html.replace("</head>", '<link rel="apple-touch-icon" href="apple-touch-icon.png">\n</head>')
    index.write_text(html,encoding="utf-8")
