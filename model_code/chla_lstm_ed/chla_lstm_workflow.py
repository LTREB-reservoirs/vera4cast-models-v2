# Workflow script
# Author: Austin Delany
# Date: 07Oct2026

# Purpose: run the chla encoder-decoder LSTM forecasting workflow for VERA.
#
# Ported to v2 (VERA Forecasting Challenge v2):
# - One forecast per run, for the reference date given as the argument, else REFERENCE_DATE,
#   else today (UTC). The v1 rerun of missed dates (which read the v1 forecast archive) is gone;
#   --no-reruns is still accepted and ignored.
# - Targets are the v2 parquet targets and all weather comes from dynamical.org through
#   challenge-tools (python/build_forecast_data.py). If the GEFS run of the day before the
#   reference date is not complete yet, the script exits quietly (status 0) without a file.
# - The forecast is written as forecasts/ensemble-<date>-chla_lstm_ed.parquet (v2 columns) and
#   submitted with `python -m challenge_tools submit <file>` from the repository root
#   (--dry-run when DRY_RUN=true), instead of daily-*.csv.gz submitted by vera4castHelpers.
#
# Usage (from the repository root):
#   uv run --frozen --project model_code/chla_lstm_ed/environment \
#     python model_code/chla_lstm_ed/chla_lstm_workflow.py [YYYY-MM-DD]

import argparse
import datetime as dt
import os
import subprocess
import sys
from pathlib import Path

MODEL_DIR = Path(__file__).resolve().parent
REPO_DIR = MODEL_DIR.parents[1]
sys.path.insert(0, str(MODEL_DIR / "python"))

from challenge_tools.weather import RunNotReady  # noqa: E402
from forecast import run_forecast  # noqa: E402

challenge_model_name = "chla_lstm_ed"
config_file = MODEL_DIR / "config" / "model_config.yml"
forecasts_dir = REPO_DIR / "forecasts"


def reference_date(arg: str | None) -> dt.date:
    """The argument, else REFERENCE_DATE, else today (UTC)."""
    value = arg or os.environ.get("REFERENCE_DATE")
    if value:
        return dt.date.fromisoformat(value)
    return dt.datetime.now(dt.timezone.utc).date()


def submit(path: Path) -> None:
    """Check and upload a forecast file with challenge-tools (DRY_RUN=true: check only)."""
    command = [sys.executable, "-m", "challenge_tools", "submit", str(path)]
    if os.environ.get("DRY_RUN", "").lower() in ("true", "1", "yes"):
        command.append("--dry-run")
    subprocess.run(command, cwd=REPO_DIR, check=True)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("forecast_start", nargs="?", default=None,
                        help="forecast reference date, e.g. 2026-10-07 "
                             "(default: REFERENCE_DATE, else today UTC)")
    parser.add_argument("--no-reruns", action="store_true", help="ignored (kept for v1 callers)")
    args = parser.parse_args()

    today = reference_date(args.forecast_start)
    print(f"==== Generating forecast for {today} ====")
    try:
        run_forecast(today, config_file=config_file, out_dir=forecasts_dir,
                     vera4cast_model_id=challenge_model_name)
    except RunNotReady as error:
        print(f"{error} No forecast for {today}; a later run makes it.")
        return

    path = forecasts_dir / f"ensemble-{today}-{challenge_model_name}.parquet"
    sys.stdout.flush()
    submit(path)


if __name__ == "__main__":
    main()
