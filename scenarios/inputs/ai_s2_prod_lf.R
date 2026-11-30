# LF deltas: Karger et al. (2026) Moderate Economists LFPR medians (60.7% in
# 2030, 57.0% in 2050; Tables 25-26), converted from calendar to fiscal years.
#
# Implied LFPR path (CBO civilian noninstitutional population; FY2026
# history 62.41%):
#   FY2027: 61.95%   FY2032: 59.97%
#   FY2028: 61.49%   FY2033: 59.71%
#   FY2029: 61.03%   FY2034: 59.46%
#   FY2030: 60.57%   FY2035: 59.24%
#   FY2031: 60.26%
#
# The LFPR ramp reaches the 2030 target (60.57% in FY2030) from the last
# history year. The default baseline's FY2026 labor force is history
# (172.655 million, CBO's FY2026 potential labor force), so the ramp runs
# over FY2027-FY2030: the original path's FY2026 log step in the labor-force
# level relative to CBO's path is spread equally over its four FY2027-FY2030
# steps (each gains a quarter of it), so the level equals the original
# FY2026-start path from FY2030 on. FY2031-FY2035 deltas are unchanged.
# FY2027-FY2029 LFPR values above are approximate (labor-force ratio to
# CBO's path times the original LFPR path's population).
#
# FY2036 is beyond the original FY2026-FY2035 path. It holds the FY2035
# delta forward.

scenario <- list(
  id    = "ai_s2_prod_lf",
  label = "S2: Prod+LF",
  color = "#E8601C",
  # user_delta_prod: Karger et al. (2026) Moderate NFB output/hour growth (~2.5%) less the
  # CBO output/hour-vs-GDP/employed wedge (-0.319 pp, 2031-35 avg), a flat lq* target of
  # 2.181%, less baseline glqstar rounded to two decimals.
  user_deltas = list(
    user_delta_prod = c(0.301,
                        0.431,
                        0.521,
                        0.581,
                        0.621,
                        0.641,
                        0.661,
                        0.671,
                        0.681,
                        0.691),
    user_delta_lf   = c(-0.646440957,
                        -0.643840520,
                        -0.634845476,
                        -0.636647766,
                        -0.427200888,
                        -0.391830856,
                        -0.372017336,
                        -0.377888501,
                        -0.379559281,
                        -0.379559281)
  )
)
