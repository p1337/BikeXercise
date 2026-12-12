#!/usr/bin/env python3
"""Run actual SensorHub FTMS methods with an isolated, recording transport.

No production Swift file is rewritten. Each method is copied verbatim from
the checkout being tested into a temporary harness; ambiguous/missing anchors
fail. The fixture replaces radio/measurement input, never FTMS decisions.
"""
import argparse
import hashlib
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


def member(source: str, anchor: str) -> str:
    lines = source.splitlines(keepends=True)
    starts = [i for i, line in enumerate(lines) if line.startswith("    " + anchor)]
    if len(starts) != 1:
        raise RuntimeError(f"Expected exactly one production member: {anchor}; found {len(starts)}")
    start = starts[0]
    if "{" in lines[start] and lines[start].rstrip().endswith("}"):
        return lines[start]
    for end in range(start + 1, len(lines)):
        if lines[end].rstrip("\r\n") == "    }":
            return "".join(lines[start:end + 1])
    raise RuntimeError(f"Unterminated production member: {anchor}")


def callback(source: str, parameter: str) -> str:
    needle = "        " + parameter
    if source.count(needle) != 1:
        raise RuntimeError(f"The production callback must be unique: {parameter}")
    middle = source.index(needle)
    start = source.rfind("    func peripheral(\n", 0, middle)
    if start < 0:
        raise RuntimeError(f"Missing callback declaration: {parameter}")
    end = source.index("\n    }", middle) + len("\n    }")
    return source[start:end] + "\n"


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("repository", nargs="?", type=Path, default=Path(__file__).resolve().parents[2])
    parser.add_argument("--swiftc", default=shutil.which("swiftc"))
    parser.add_argument("--assemble-only", type=Path, help="Write the exact extracted fixture without compiling")
    args = parser.parse_args()
    repo = args.repository.resolve()
    sources = repo / "Streckenschmiede" / "Sources"
    source = (sources / "SensorHub.swift").read_text()
    anchors = [
        "private enum RoadTrainerPhase:",
        "private struct RoadTrainerSession {", "var currentWorkoutTrainerAuthorization:",
        "var trainerPowerControlRange:", "var trainerGradeControlRange:",
        "func requestWorkoutPower(", "func setTrainerPower(", "func setTrainerGrade(",
        "var trainerTransportReady:", "private func readyFTMSControlPoint(",
        "private func isCurrentFTMSCallback(", "private func isCurrentConnectedPeripheral(",
        "private func isCurrentClickCallback(",
        "private func isCurrentFTMSStatusCallback(", "private func receiveTrainerStatus(",
        "private func recordTrainerProtocol(",
        "private func connectionAllowed(", "private func reconnectIDs(", "private func roadTrainerIssue(",
        "private func sensorBootstrapEligible(", "private func sensorBootstrapObjectIsCurrent(",
        "private func cancelSensorBootstrap(", "private func suspendSensorBootstrapRetries(",
        "private func resumeSensorBootstrapRetries(", "private func beginSensorDiscovery(",
        "private func sensorBootstrapSucceeded(", "private func scheduleSensorBootstrapRetry(",
        "private func performSensorBootstrapRetry(", "private func handleSensorMetadataRead(",
        "func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {",
        "private var preferredRoadTrainerMode:", "var roadTrainerModeLabel:",
        "private func availableRoadTrainerModes(",
        "func beginRoadTrainerControl(", "func updateRoadTrainerPower(",
        "func updateRoadTrainerSimulation(", "func updateRoadTrainerResistance(", "func stopRoadTrainerControl(",
        "private func startRoadTrainerWatchdog(", "private func pollRoadTrainer(",
        "private func roadTrainerInputsReady(", "private func sendRoadTrainerCommand(",
        "private func completeRoadTrainerCommand(", "private func tryRoadTrainerModeFallback(",
        "private func activateRoadTrainerSession(",
        "private func clearRoadTrainerSession(", "func stopWorkoutTrainer(",
        "func emergencyStopTrainer(", "private func applyTrainerStopAction(",
        "func forgetDevice(", "private func forgetSavedDeviceAssignments(",
        "private func finishForgettingTrainerIfPossible(", "private func finishForgettingDevice(",
        "private func clearTrainerSelection(", "private func persistExclusions(",
        "private func isTrainer(", "private func cancelClickDeadline(",
        "private func invalidateIndoorClickInputs(",
        "private func sendTrainerCommand(", "private func handleTrainerResponse(",
        "private func requireTrainerProAccess(", "private func revokeProTrainerAccess(",
        "private func restorePersistedTrainerRecovery(", "private func recordTrainerRecovery(",
        "private func persistTrainerBeforeMotion(", "private func clearPersistedTrainerRecovery(",
        "var trainerCanAcknowledgeManualStop:", "func acknowledgeManualTrainerStop(",
        "private func handleTrainerStatus(", "private func publishTrainerMetadata(", "private func publishConfirmedTrainerTargets(",
        "private func failTrainerCommand(", "private func clearTrainerProcedure(",
        "private func loseTrainerControl(",
    ]
    production = "\n".join(member(source, anchor) for anchor in anchors)
    production += "\n" + callback(source, "didWriteValueFor characteristic: CBCharacteristic,")
    production += "\n" + callback(source, "didDiscoverCharacteristicsFor service: CBService,")
    production += "\n" + callback(source, "didUpdateNotificationStateFor characteristic: CBCharacteristic,")
    template = (repo / "Streckenschmiede" / "Tests" / "SensorHubFTMSHarness.swift").read_text()
    marker = "    // INSERT_VERBATIM_PRODUCTION_MEMBERS"
    if template.count(marker) != 1:
        raise RuntimeError("Harness insertion point must be unique")
    combined = template.replace(marker, production)
    print("SensorHub source SHA-256: " + hashlib.sha256(source.encode()).hexdigest(), flush=True)
    print(f"Verbatim production members: {len(anchors) + 3}", flush=True)
    if args.assemble_only:
        args.assemble_only.parent.mkdir(parents=True, exist_ok=True)
        args.assemble_only.write_text(combined)
        print(f"Assembled fixture: {args.assemble_only}", flush=True)
        return
    if not args.swiftc:
        parser.error("swiftc is required unless --assemble-only is used")
    with tempfile.TemporaryDirectory(prefix="bikexercise-ftms-hub-") as temporary:
        root = Path(temporary)
        fixture = root / "SensorHubFTMSFixture.swift"
        fixture.write_text(combined)
        executable = root / "sensor-hub-ftms-tests"
        # Direct toolchain binaries (xcrun --find swiftc) do not inherit
        # xcrun's SDK selection. The fixture runs on the macOS host, not iOS.
        sdk_args = []
        if sys.platform == "darwin":
            sdk = subprocess.check_output(
                ["xcrun", "--sdk", "macosx", "--show-sdk-path"],
                text=True, timeout=30).strip()
            if not sdk or not Path(sdk).is_dir():
                raise RuntimeError("macOS SDK is unavailable for the FTMS fixture")
            sdk_args = ["-sdk", sdk]
        command = [args.swiftc, *sdk_args, "-swift-version", "5",
                   str(sources / "FTMSControl.swift"), str(sources / "RoadTrainerPowerRamp.swift"),
                   str(sources / "TrainerTargetLimitPolicy.swift"), str(sources / "TrainerRecoveryJournal.swift"),
                   str(sources / "RoadTrainerSimulation.swift"), str(sources / "ClickBridgeCore.swift"),
                   str(sources / "SensorForgetPolicy.swift"), str(sources / "SensorSourceSelection.swift"),
                   str(sources / "RoadTrainerCompatibility.swift"),
                   str(sources / "SensorBootstrapRetryPolicy.swift"), str(sources / "SensorParsing.swift"),
                   str(sources / "ClickReceptionPolicy.swift"),
                   str(fixture), "-o", str(executable)]
        subprocess.run(command, check=True, timeout=120)
        subprocess.run([str(executable)], check=True, timeout=30)


if __name__ == "__main__":
    main()
