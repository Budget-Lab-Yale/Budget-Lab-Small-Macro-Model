# Military conflict scenario - defense outlay path
# Source: defense_outlays_data.xlsx, column F ("Primary Outlays Delta")
# for FY2026-FY2035.
#
# Formula used in the source workbook:
#   (BR2027 Discretionary Defense Outlays + BR2027 Mandatory
#    - Baseline Discretionary Defense Outlays) / Potential GDP * 100
#
# The source divided billions of dollars by CBO's February 2026 nominal
# potential GDP (Economic Projections, sheet "3. Fiscal Year", row 21).
# Multiplying its percentages back by that series recovers the dollar
# path below. The deltas here divide the same dollars by nominal potential
# GDP (GDP$star) of the default baseline, the denominator of rgfop_star.
# The FY2026 amount ($18.710B) falls before the FY2027-FY2036 window.
#
#   FY    Dollars ($B)  Baseline GDP$star ($B)  Delta (pp of potential GDP)
#   2027     483.860         34007.987          1.4228
#   2028     207.684         35527.583          0.5846
#   2029     272.367         37051.221          0.7351
#   2030     296.741         38625.115          0.7683
#   2031     317.434         40260.736          0.7884
#   2032     317.550         41940.017          0.7572
#   2033     303.738         43666.079          0.6956
#   2034     293.159         45448.706          0.6450
#   2035     278.112         47291.452          0.5881
#   2036     278.112         49194.029          0.5653
#
# The source has no FY2036 value. FY2036 holds the FY2035 dollar amount
# forward.
#
# The FY2027 spike includes $350B of one-time mandatory defense spending
# from the Administration's 2027 Budget Request.
scenario <- list(
  id    = "alt_military_conflict",
  label = "Military conflict scenario",
  color = "#4DAC26",
  user_deltas = list(
    user_delta_rgfop = c(
      1.4227834274935043,    # FY2027
      0.58457114529058429,   # FY2028
      0.73510937633233386,   # FY2029
      0.76825919999377068,   # FY2030
      0.78844558753044236,   # FY2031
      0.75715277190014507,   # FY2032
      0.69559256810203496,   # FY2033
      0.6450326702460365,    # FY2034
      0.58808091181968969,   # FY2035
      0.56533690259839342    # FY2036, FY2035 dollars held
    )
  )
)
