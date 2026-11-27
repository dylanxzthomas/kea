"""Check the shared movement rules and contrast for signed figures and pills."""

from colorsys import rgb_to_hsv
from pathlib import Path
import re
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[2]


def rgb(hex_value):
    return tuple(int(hex_value[index:index + 2], 16) / 255 for index in (0, 2, 4))


def contrast(first, second):
    def luminance(color):
        linear = [channel / 12.92 if channel <= 0.04045 else ((channel + 0.055) / 1.055) ** 2.4 for channel in color]
        return sum(channel * weight for channel, weight in zip(linear, (0.2126, 0.7152, 0.0722)))

    low, high = sorted((luminance(first), luminance(second)))
    return (high + 0.05) / (low + 0.05)


def check_contrast(source):
    shades = {}
    for family in ("amountGain", "amountLoss", "percentGain", "percentLoss"):
        palette = re.search(rf"let {family}: \[Color\] = \[(.*?)\]", source, re.S)[1]
        pairs = re.findall(r"light: 0x([0-9A-F]{6}), dark: 0x([0-9A-F]{6})", palette)
        assert len(pairs) == 3, family
        shades[family] = pairs
        for light, dark in pairs:
            for value, backgrounds in ((light, ("F6F8FC", "EDF1F8", "E4E9F2")),
                                       (dark, ("0B0C0F", "151821", "222634"))):
                foreground = rgb(value)
                hue = rgb_to_hsv(*foreground)[0] * 360
                in_direction = 70 <= hue <= 175 if family.endswith("Gain") else hue >= 330 or hue <= 20
                assert in_direction, (family, value, "green or red by direction")
                for background in backgrounds:
                    base = rgb(background)
                    pill = tuple(text * 0.12 + surface * 0.88 for text, surface in zip(foreground, base))
                    assert contrast(foreground, pill) >= 4.5, (family, value, background)
                if family.startswith("percent"):
                    tile = tuple(text * 0.22 + surface * 0.78 for text, surface in zip(foreground, rgb(backgrounds[0])))
                    assert contrast(foreground, tile) >= 4.5, (family, value, "heat map")
    for index, backgrounds in enumerate((("F6F8FC", "EDF1F8", "E4E9F2"), ("0B0C0F", "151821", "222634"))):
        assert len({pair[index] for pairs in shades.values() for pair in pairs}) == 12, "Each unit, direction and magnitude has its own shade"
        for family, pairs in shades.items():
            saturation = [rgb_to_hsv(*rgb(pair[index]))[1] for pair in pairs]
            assert saturation[0] < saturation[1] < saturation[2], (family, index, "magnitude saturation")
        for direction in ("Gain", "Loss"):
            for amount, percent in zip(shades["amount" + direction], shades["percent" + direction]):
                amount_hue = rgb_to_hsv(*rgb(amount[index]))[0]
                percent_hue = rgb_to_hsv(*rgb(percent[index]))[0]
                hue_gap = abs(amount_hue - percent_hue)
                assert min(hue_gap, 1 - hue_gap) * 360 >= 15, (direction, amount[index], percent[index])
                for background in backgrounds:
                    base = rgb(background)
                    pill = tuple(tint * 0.12 + surface * 0.88 for tint, surface in zip(rgb(amount[index]), base))
                    assert contrast(rgb(percent[index]), pill) >= 4.5, (direction, percent[index], background, "paired pill")


def main():
    source = (ROOT / "App/DesignSystem.swift").read_text()
    check_contrast(source)
    rules = source.split("// BEGIN FOUNDATION CHANGE MAGNITUDE\n", 1)[1].split("// END FOUNDATION CHANGE MAGNITUDE", 1)[0]
    with tempfile.TemporaryDirectory(prefix="kea-change-tint-") as directory:
        path = Path(directory) / "check.swift"
        path.write_text("import Foundation\n" + rules + """
precondition(ChangeMagnitude.band(0, relativePercent: 12) == nil)
precondition(ChangeMagnitude.band(.nan, relativePercent: 10) == nil)
precondition(ChangeMagnitude.band(1, relativePercent: Decimal(string: "0.99")) == .subtle)
precondition(ChangeMagnitude.band(-1, relativePercent: Decimal(string: "-0.99")) == .subtle)
precondition(ChangeMagnitude.band(1, relativePercent: 1) == .regular)
precondition(ChangeMagnitude.band(-1, relativePercent: Decimal(string: "-4.99")) == .regular)
precondition(ChangeMagnitude.band(-1, relativePercent: -5) == .strong)
precondition(ChangeMagnitude.band(1, relativePercent: 5) == .strong)
precondition(ChangeMagnitude.band(20_000, relativePercent: nil) == .regular)
precondition(ChangeMagnitude.band(-20_000, relativePercent: .nan) == .regular)
precondition(ChangeMagnitude.relativePercent(change: -7, baseline: 100) == -7)
precondition(ChangeMagnitude.relativePercent(change: 7, baseline: 0) == nil)
precondition(ChangeMagnitude.relativePercent(change: 7, baseline: -100) == nil)
""")
        subprocess.run(["xcrun", "swift", str(path)], check=True, cwd=ROOT, timeout=60)
    print("Kea change magnitude and light/dark tint contrast passed")


if __name__ == "__main__":
    main()
