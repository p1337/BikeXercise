#!/usr/bin/env bash
# Apple CLI integration test only. Does not verify native iOS data protection.
set -euo pipefail
repo=$(cd "${1:?provide exact repository checkout}" && pwd)
[[ $(uname -s) == Darwin ]] || { echo 'Apple SDK required'; exit 2; }
src="$repo/Streckenschmiede/Sources"
c="$repo/Streckenschmiede/Tests/ArchiveOwnerCandidate"
[[ $(git hash-object "$src/UnifiedRideStore.swift") == f9e1073e5eaff5a51ca6dfabd9c4700844de0f62 ]] || { echo 'UnifiedRideStore base changed; review isolation patch'; exit 2; }
b=$(mktemp -d); trap 'rm -rf "$b"' EXIT
# Only redirect the database root and omit the iOS file-protection attribute.
# All SQL and serialization methods are copied from the verified actual source.
python3 - "$src/UnifiedRideStore.swift" "$b/UnifiedRideStore.fixture.swift" <<'PY'
from pathlib import Path
import sys
s=Path(sys.argv[1]).read_text()
a=s.index('    static func directory() throws -> URL {')
z=s.index('    private static func withDB<T>',a)
s=s[:a]+'''    static func directory() throws -> URL {
        guard let path = ProcessInfo.processInfo.environment["BX_FIXTURE_ROOT"], !path.isEmpty else { fatalError("isolated fixture required") }
        let root = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try UnifiedRideDBStoragePathPolicy.requireRealDirectory(root)
        return root
    }

'''+s[z:]
line='        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: url.path)\n'
assert s.count(line)==1
s=s.replace(line,'',1)
a='''            guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
                throw failure("Anwendungsdatenverzeichnis nicht verfügbar")
            }
            let root = support.appendingPathComponent("BikeXercise", isDirectory: true)'''
z='''            guard let path = ProcessInfo.processInfo.environment["BX_FIXTURE_ROOT"], !path.isEmpty else { fatalError("isolated fixture required") }
            let root = URL(fileURLWithPath: path, isDirectory: true)'''
assert s.count(a)==1
s=s.replace(a,z,1)
Path(sys.argv[2]).write_text(s)
PY
xcrun swiftc -swift-version 5 \
    "$src/HealthRideActivityOrigin.swift" "$src/HealthRideSpeedCapture.swift" "$src/HealthRidePauseTimeline.swift" \
    "$src/RideSessionOwnershipEvidence.swift" "$src/RideSessionEngine.swift" \
    "$src/HealthRideOriginalSamplesCore.swift" "$src/HealthOriginalSamplesChunkTable.swift" \
    "$src/UnifiedRideDBStoragePathPolicy.swift" "$src/HealthOriginalRemovalIdentity.swift" \
    "$src/HealthOriginalGPXFingerprint.swift" "$src/HealthOriginalRemovalRecovery.swift" \
    "$src/LibraryRouteMembership.swift" "$src/LibraryRouteMembershipTable.swift" \
    "$src/GhostReference.swift" "$src/GhostTrainingCapture.swift" \
    "$src/LibraryTrainingHistory.swift" "$src/HealthExportCheckpointTable.swift" \
    "$src/HealthExportReconciliation.swift" "$src/UnifiedRideDBAccessGate.swift" \
    "$src/HealthOriginalInventoryDB.swift" "$src/ArchiveRetryStorageFailurePolicy.swift" \
    "$b/UnifiedRideStore.fixture.swift" "$src/RideArchive.swift" \
    "$src/HealthOriginalArchiveLifecycle.swift" "$src/HealthOriginalArchiveWriteGate.swift" \
    "$c/GPXReadOnlyInventory.swift" "$c/HealthOriginalFinalizationPolicy.swift" \
    "$c/HealthOriginalArchiveOwnerAdapter.swift" "$c/ArchiveCommitLeaseGate.swift" "$c/HealthOriginalArchiveOwnerAdapterSelfTest.swift" \
    -lsqlite3 -o "$b/owner"
mkdir "$b/real"; ln -s "$b/real" "$b/alias"
BX_FIXTURE_ROOT="$b/alias/owner" "$b/owner"

# Actual production ownership policy, isolated temporary session fixture.
xcrun swiftc -swift-version 5 "$src/RideSessionOwnershipEvidence.swift" \
    "$c/RideSessionOwnershipHardlinkSelfTest.swift" -o "$b/session-owner"
"$b/session-owner"

# Actual session + production GPX encoder/decoder; worker candidates remain
# in the isolated test target. No HealthKit or production storage.
xcrun swiftc -swift-version 5 \
    "$src/HealthRideActivityOrigin.swift" "$src/HealthRideSpeedCapture.swift" "$src/HealthRidePauseTimeline.swift" \
    "$src/RideSessionOwnershipEvidence.swift" "$src/RideSessionEngine.swift" \
    "$src/HealthRideOriginalSamplesCore.swift" "$src/RideArchive.swift" \
    "$src/GPXCodec.swift" "$src/RideSensorRecording.swift" \
    "$c/ArchiveFinalizedSnapshotInput.swift" "$c/ArchiveFinalizedGPXPlan.swift" \
    "$c/ArchiveFinalizedNativeSelfTest.swift" -o "$b/finalized-native"
"$b/finalized-native"

# Join the native GPX encoder and the isolated real SQLite worker in one
# exercise. Still no production storage, device data or HealthKit.
xcrun swiftc -swift-version 5 -D BX_NATIVE_ARCHIVE_WORKER \
    "$src/HealthRideActivityOrigin.swift" "$src/HealthRideSpeedCapture.swift" "$src/HealthRidePauseTimeline.swift" \
    "$src/RideSessionOwnershipEvidence.swift" "$src/RideSessionEngine.swift" \
    "$src/HealthRideOriginalSamplesCore.swift" "$src/HealthOriginalSamplesChunkTable.swift" \
    "$src/UnifiedRideDBStoragePathPolicy.swift" "$src/HealthOriginalRemovalIdentity.swift" \
    "$src/HealthOriginalGPXFingerprint.swift" "$src/HealthOriginalRemovalRecovery.swift" \
    "$src/LibraryRouteMembership.swift" "$src/LibraryRouteMembershipTable.swift" \
    "$src/GhostReference.swift" "$src/GhostTrainingCapture.swift" \
    "$src/LibraryTrainingHistory.swift" "$src/HealthExportCheckpointTable.swift" \
    "$src/HealthExportReconciliation.swift" "$src/UnifiedRideDBAccessGate.swift" \
    "$src/HealthOriginalInventoryDB.swift" "$src/ArchiveRetryStorageFailurePolicy.swift" \
    "$b/UnifiedRideStore.fixture.swift" "$src/RideArchive.swift" \
    "$src/HealthOriginalArchiveLifecycle.swift" "$src/HealthOriginalArchiveWriteGate.swift" \
    "$src/GPXCodec.swift" "$src/RideSensorRecording.swift" \
    "$c/GPXReadOnlyInventory.swift" "$c/HealthOriginalFinalizationPolicy.swift" \
    "$c/HealthOriginalArchiveOwnerAdapter.swift" "$c/ArchiveCommitLeaseGate.swift" \
    "$c/ArchiveFinalizedSnapshotInput.swift" "$c/ArchiveFinalizedGPXPlan.swift" \
    "$c/ArchiveFinalizedWorkerCommand.swift" "$c/ArchiveFinalizedWorkerCommandSelfTest.swift" \
    -lsqlite3 -o "$b/worker-command"
BX_FIXTURE_ROOT="$b/command-store" "$b/worker-command"
