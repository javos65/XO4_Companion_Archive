# plugin.py - helper functions of the DVI_Mon1 IP (parameter derivation and design rule checks).

_COLOR_RGB565 = {
    "Black": 0x0000,
    "Green": 0x07E0,
    "Amber": 0xFD40,
    "White": 0xFFFF,
    "Red":   0xF800,
    "Blue":  0x2973,
    "Light Blue": 0x737D,
}


def color_to_rgb565(name):
    """RGB565 value of a colour name of the option lists."""
    return _COLOR_RGB565.get(str(name), 0x0000)


def screen_is_hires(screen_size):
    """1 when the 90 x 60 characters (720 x 480 video) screen is selected."""
    return 1 if str(screen_size).startswith("90") else 0


def screen_is_border(screen_size):
    """1 when the 70 x 50 characters screen with a 40 pixel passive border (640 x 480 video) is selected."""
    return 1 if str(screen_size).startswith("70") else 0


def screen_is_double(screen_size):
    """1 when the 40 x 30 (double pixel) screen is selected, 0 for 80 x 60."""
    return 1 if str(screen_size).startswith("40") else 0


def font_is_c64(font_type):
    """1 when the C64 style font is selected, 0 for the standard font."""
    return 1 if str(font_type).startswith("C64") else 0


def check_colors(text_color, bg_color):
    """Design rule: text and background colour must differ (no black on black)."""
    if str(text_color) == str(bg_color):
        PluginUtil.post_error("ERROR -- Text color and background color must not be equal (" + str(text_color) + " on " + str(bg_color) + ")")
        return False
    return True
