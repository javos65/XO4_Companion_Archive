# dvi_tx IP Catalog plugin: derived parameters, clock advice and checks.
# PluginUtil is provided by the Radiant IP framework.

_MODES = {
    # mode: (f_pix MHz, f_ser MHz, lane Mbps, PLL hint for a 12 MHz reference)
    "640x480p60":  (25.2,   126.0,   252.0,
                    "12 MHz x 10.5 (frac-N) = VCO 504 MHz; CLKOP /4 = 126 MHz, CLKOS /20 = 25.2 MHz"),
    "1280x720p30": (37.125, 185.625, 371.25,
                    "12 MHz x 15.46875 (frac-N) = VCO 556.875 MHz; CLKOP /3 = 185.625 MHz, CLKOS /15 = 37.125 MHz"),
}

DDRX1_MAX_MBPS = 300.0   # MachXO4 generic DDRX1 output, FPGA-DS-02125


def fn_rgb_w(pixel_fmt):
    return 6 if pixel_fmt == "RGB666" else 8


def fn_fifo_aw(depth):
    d = int(depth)
    aw = 0
    while (1 << aw) < d:
        aw += 1
    return aw


def fn_adv_clk_pix(mode):
    return "%.3f MHz" % _MODES[mode][0]


def fn_adv_clk_ser(mode):
    return "%.3f MHz (5 x clk_pix, same PLL, aligned edges)" % _MODES[mode][1]


def fn_adv_lane_rate(mode):
    r = _MODES[mode][2]
    if r > DDRX1_MAX_MBPS:
        return "%.2f Mbps per lane - EXCEEDS the %d Mbps DDRX1 limit" % (r, DDRX1_MAX_MBPS)
    return "%.2f Mbps per lane (DDRX1 limit %d Mbps)" % (r, DDRX1_MAX_MBPS)


def fn_adv_pll(mode):
    return _MODES[mode][3]


def fn_adv_axi_clk(mode):
    return ">= %.3f MHz recommended (any phase; async FIFO)" % _MODES[mode][0]


def fn_check_mode(mode):
    if _MODES[mode][2] > DDRX1_MAX_MBPS:
        PluginUtil.post_warning(
            "WARNING  --  %s needs %.2f Mbps per lane, above the %d Mbps DDRX1 output "
            "limit of MachXO4 generic I/O (FPGA-DS-02125). Out of specification; disable "
            "the post-PAR timing check stop to build it." % (mode, _MODES[mode][2], DDRX1_MAX_MBPS))
    return 1
