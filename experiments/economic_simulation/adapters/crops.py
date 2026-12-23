"""Water-limited crop yield under constant weather (AquaCrop-OSPy)."""

import os
from .validation import number, record, require_runtime

FRAMEWORK = ("aquacrop", "3.1.2", "Apache-2.0")
CROPS = ("Maize", "Wheat", "Soybean", "Sorghum", "Barley", "Potato", "Tomato")
SOILS = ("SandyLoam", "Loam", "ClayLoam", "Clay", "Sand")


def run_crops(
    crop="Maize",
    soil="SandyLoam",
    rain_mm_per_day=2.0,
    evaporation_mm_per_day=5.0,
    low_celsius=12.0,
    high_celsius=28.0,
    irrigation_trigger=0,
):
    """``irrigation_trigger`` refills soil below that % of available water; 0 is rainfed."""
    if crop not in CROPS or soil not in SOILS:
        raise ValueError(f"crop must be in {CROPS} and soil in {SOILS}")
    weather = {
        "MinTemp": number("low_celsius", low_celsius, -20, 45),
        "MaxTemp": number("high_celsius", high_celsius, -10, 55),
        "Precipitation": number("rain_mm_per_day", rain_mm_per_day, 0, 100),
        "ReferenceET": number(
            "evaporation_mm_per_day", evaporation_mm_per_day, 0.1, 20
        ),
    }
    if high_celsius < low_celsius:
        raise ValueError("high_celsius must not be below low_celsius")
    trigger = number("irrigation_trigger", irrigation_trigger, 0, 100)
    os.environ.setdefault("DEVELOPMENT", "True")
    require_runtime("aquacrop", FRAMEWORK[1], "crops")
    import pandas
    from aquacrop import (
        AquaCropModel,
        Crop,
        InitialWaterContent,
        IrrigationManagement,
        Soil,
    )

    days = pandas.date_range("2001-01-01", "2002-12-31")
    model = AquaCropModel(
        "2001/04/15",
        "2002/04/14",
        pandas.DataFrame(weather | {"Date": days})[[*weather, "Date"]],
        Soil(soil),
        Crop(crop, planting_date="05/01"),
        InitialWaterContent(value=["FC"]),
        irrigation_management=IrrigationManagement(1, SMT=[trigger] * 4)
        if trigger
        else IrrigationManagement(0),
    )
    model.run_model(till_termination=True)
    season = model._outputs.final_stats.iloc[0]
    return record(
        "crops",
        FRAMEWORK,
        {
            "crop": crop,
            "soil": soil,
            "irrigation_trigger": trigger,
            "rain_mm_per_day": weather["Precipitation"],
            "evaporation_mm_per_day": weather["ReferenceET"],
            "low_celsius": weather["MinTemp"],
            "high_celsius": weather["MaxTemp"],
        },
        {
            "dry_yield_tonnes_per_hectare": float(season["Dry yield (tonne/ha)"]),
            "irrigation_mm": float(season["Seasonal irrigation (mm)"]),
        },
        [
            "The same weather every day; soil starts at field capacity.",
            "No pests, disease, nutrient limits, labour or prices.",
        ],
    )
