#!/usr/bin/env python3
"""Exercise the actual SensorHub Click callbacks with a recording BLE fixture.

Production members are inserted verbatim, including transport invalidation and
the entire value/write callbacks. Radio, UI and unrelated sensor consumers are
explicit test boundaries. No production source is rewritten.
"""
import argparse
import hashlib
import importlib.util
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


def extract_callback(source: str, declaration: str, parameter: str) -> str:
    needle = "        " + parameter
    if source.count(needle) != 1:
        raise RuntimeError(f"Expected a unique callback: {parameter}")
    middle = source.index(needle)
    start = source.rfind("    func " + declaration + "(\n", 0, middle)
    if start < 0:
        raise RuntimeError(f"Missing callback declaration: {parameter}")
    end = source.index("\n    }", middle) + len("\n    }")
    return source[start:end] + "\n"


def assemble(repo: Path, source_path: Path | None = None) -> tuple[str, str, int]:
    helper_path = repo / "Streckenschmiede/scripts/test_sensor_hub_ftms.py"
    spec = importlib.util.spec_from_file_location("sensor_hub_member_reader", helper_path)
    if spec is None or spec.loader is None:
        raise RuntimeError("Cannot load the existing production-member extractor")
    helper = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(helper)
    source = (source_path or repo / "Streckenschmiede/Sources/SensorHub.swift").read_text()
    anchors = [
        "private func connectionAllowed(", "private func isTrainer(",
        "private func isCurrentConnectedPeripheral(",
        "private func prepareConnectedClickDiscovery(",
        "private func maybeInitializeClick(", "private func sendClickPayload(",
        "private func handleClickPacket(", "private func recoverClickPacketIssue(",
        "private func invalidateIndoorClickInputs(",
        "private func suspendClickButtonsForNotificationLoss(",
        "private func failClick(", "private func cancelClickDeadline(",
        "private func invalidateBluetoothTransport(",
    ]
    # Optional only to let this same regression reproduce the pre-fix failure.
    # Corrected production callbacks call the helper, so omitting it there is
    # also a compile error; this never substitutes an implementation.
    current_channel = "private func isCurrentClickCallback("
    if "    " + current_channel in source:
        anchors.append(current_channel)
    bootstrap_anchors = [
        "private func reconnectIDs(", "private func sensorBootstrapEligible(",
        "private func sensorBootstrapObjectIsCurrent(", "private func cancelSensorBootstrap(",
        "private func sensorBootstrapSucceeded(", "private func scheduleSensorBootstrapRetry(",
        "private func performSensorBootstrapRetry(", "private func handleSensorMetadataRead(",
    ]
    if "    private func sensorBootstrapEligible(" in source:
        anchors.extend(bootstrap_anchors)
    production = "\n".join(helper.member(source, anchor) for anchor in anchors)
    callbacks = [
        ("centralManager", "didDisconnectPeripheral peripheral: CBPeripheral,"),
        ("peripheral", "didDiscoverCharacteristicsFor service: CBService,"),
        ("peripheral", "didUpdateNotificationStateFor characteristic: CBCharacteristic,"),
        ("peripheral", "didUpdateValueFor characteristic: CBCharacteristic,"),
        ("peripheral", "didWriteValueFor characteristic: CBCharacteristic,"),
    ]
    production += "\n" + "\n".join(
        extract_callback(source, declaration, parameter) for declaration, parameter in callbacks)
    input_start = source.index("struct IndoorClickInput {\n")
    input_end = source.index("\n}", input_start) + len("\n}")
    input_type = source[input_start:input_end]
    template = (repo / "Streckenschmiede/Tests/SensorHubClickHarness.swift").read_text()
    marker = "    // INSERT_VERBATIM_PRODUCTION_MEMBERS"
    input_marker = "// INSERT_VERBATIM_INPUT_TYPE"
    if template.count(marker) != 1 or template.count(input_marker) != 1:
        raise RuntimeError("Click harness insertion points must be unique")
    combined = template.replace(marker, production).replace(input_marker, input_type)
    return combined, hashlib.sha256(source.encode()).hexdigest(), len(anchors) + len(callbacks) + 1


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("repository", nargs="?", type=Path, default=Path(__file__).resolve().parents[2])
    parser.add_argument("--swiftc", default=shutil.which("swiftc"))
    parser.add_argument("--source-file", type=Path, help="Use an exact historical SensorHub for regression reproduction")
    parser.add_argument("--assemble-only", type=Path, help="Write the assembled fixture without claiming compilation")
    args = parser.parse_args()
    repo = args.repository.resolve()
    combined, digest, count = assemble(repo, args.source_file)
    print("SensorHub Click source SHA-256: " + digest, flush=True)
    print(f"Verbatim production members: {count}", flush=True)
    if args.assemble_only:
        args.assemble_only.write_text(combined)
        print("Assembled only; Swift compilation and execution were not performed.", flush=True)
        return
    if not args.swiftc:
        parser.error("swiftc is required (or use --assemble-only for extraction validation)")
    sdk_args = []
    if sys.platform == "darwin":
        sdk = subprocess.check_output(
            ["xcrun", "--sdk", "macosx", "--show-sdk-path"], text=True, timeout=30).strip()
        if not sdk or not Path(sdk).is_dir():
            raise RuntimeError("macOS SDK is unavailable for the Click fixture")
        sdk_args = ["-sdk", sdk]
    with tempfile.TemporaryDirectory(prefix="bikexercise-click-hub-") as temporary:
        root = Path(temporary)
        fixture = root / "SensorHubClickFixture.swift"
        fixture.write_text(combined)
        executable = root / "sensor-hub-click-tests"
        sources = repo / "Streckenschmiede/Sources"
        files = ["ClickBridgeCore.swift", "ClickReceptionPolicy.swift", "SensorForgetPolicy.swift",
                 "SensorSourceSelection.swift", "SensorParsing.swift", "FTMSControl.swift",
                 "SensorBootstrapRetryPolicy.swift"]
        command = [args.swiftc, *sdk_args, "-swift-version", "5",
                   *[str(sources / path) for path in files], str(fixture), "-o", str(executable)]
        subprocess.run(command, check=True, timeout=120)
        subprocess.run([str(executable)], check=True, timeout=30)


if __name__ == "__main__":
    main()
