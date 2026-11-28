"""HyroxTrainer Training Engine.

Pure functions, no I/O: the Core API's job workers call these with plain
data and store the result. Every threshold marked [Guess] in the plan rules
doc lives in `config.RuleConfig` so a coach can tune it without a release.
"""

from .config import RuleConfig, DEFAULT_CONFIG, ENGINE_VERSION
from .race import STATIONS, Station, station_weights
from .targets import SegmentTargets, segment_targets
from .prediction import Benchmarks, Prediction, predict
from .skeleton import PlanRequest, Constraints
from .generator import generate_plan, GeneratedPlan
from .validator import Violation, validate

__all__ = [
    "RuleConfig", "DEFAULT_CONFIG", "ENGINE_VERSION", "STATIONS", "Station", "station_weights",
    "SegmentTargets", "segment_targets", "Benchmarks", "Prediction", "predict",
    "PlanRequest", "Constraints", "generate_plan", "GeneratedPlan", "Violation", "validate",
]
