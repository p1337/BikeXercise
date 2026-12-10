import Foundation
import SQLite3
@main enum BackupFingerprintSelfTest {
 static func main() throws {
  let fm=FileManager.default
  let root=fm.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
  try fm.createDirectory(at:root,withIntermediateDirectories:false); defer{try? fm.removeItem(at:root)}
  var n=0
  func check(_ actual:Bool,_ why:String){precondition(actual,why); n+=1}
  func rejects(_ why:String,_ body:()throws->Void){do{try body();fatalError(why)}catch{n+=1}}
  let id=UUID(), name="Fahrt-synthetic.gpx", file=root.appendingPathComponent(name)
  let legacy=HealthOriginalRemovalIdentity(rideID:id,gpxFileName:name)
  let backup=root.appendingPathComponent(legacy.backupFileName)
  let data=Data("abc".utf8), other=Data("xyz".utf8)
  try data.write(to:file)
  let fingerprint=try HealthOriginalGPXFingerprint.capture(file)
  check(fingerprint.isValid && fingerprint.kind == .present && fingerprint.byteCount==3,"present")
  let hex=fingerprint.sha256?.map{String(format:"%02x",$0)}.joined()
  check(hex=="ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad","SHA256 test vector")
  let verified=HealthOriginalRemovalIdentity(rideID:id,gpxFileName:name,fingerprint:fingerprint)
  let archive=[id:name]
  func recover(_ i:HealthOriginalRemovalIdentity,_ protected:Set<UUID>=[])throws->HealthOriginalRemovalRecovery.Result{
    try HealthOriginalRemovalRecovery.reconcile(i,verifiedPendingIdentities:[i],verifiedArchiveFileNames:archive,documents:root,ownership:.verified(protected))
  }
  check(verified.removalEvidence(verifiedArchiveFileNames:archive,documents:root,protectedSessionIDs:[],sessionStateVerified:true) == .archiveAndGPXPresent,"exact original")
  let roundtrip=try JSONDecoder().decode(HealthOriginalRemovalIdentity.self,from:JSONEncoder().encode(verified))
  check(roundtrip==verified,"durable fingerprint roundtrip")
  let old=Data("{\"rideID\":\"\(id.uuidString)\",\"gpxFileName\":\"\(name)\"}".utf8)
  let decoded=try JSONDecoder().decode(HealthOriginalRemovalIdentity.self,from:old)
  check(decoded==legacy && decoded.fingerprint==nil,"old schema decodes")
  try fm.moveItem(at:file,to:backup)
  let legacyResult=try recover(decoded)
  check(!legacyResult.restoredBackup && legacyResult.evidence == .unknown,"legacy path-only intent cannot move backup")
  let active=try recover(verified,[id]); check(!active.restoredBackup && active.evidence == .unknown,"active owner protected")
  try other.write(to:backup)
  let wrong=try recover(verified)
  check(!wrong.restoredBackup && wrong.evidence == .unknown,"same-sized wrong bytes refused")
  check(!fm.fileExists(atPath:file.path),"wrong backup not promoted")
  check(try Data(contentsOf:backup)==other,"wrong bytes unchanged")
  try data.write(to:backup)
  let hard=root.appendingPathComponent("hard.gpx"); try fm.linkItem(at:backup,to:hard)
  let linked=try recover(verified); check(!linked.restoredBackup && linked.evidence == .unknown,"hardlink refused")
  try fm.removeItem(at:hard); try fm.removeItem(at:backup)
  try fm.createSymbolicLink(at:backup,withDestinationURL:file)
  rejects("dangling symlink cannot count as absent"){_ = try HealthOriginalGPXFingerprint.capture(backup)}
  let symlink=try recover(verified); check(!symlink.restoredBackup && symlink.evidence == .unknown,"symlink refused")
  try fm.removeItem(at:backup); try data.write(to:backup)
  let restored=try recover(verified); check(restored.restoredBackup && restored.evidence == .archiveAndGPXPresent,"correct backup restored")
  check(try Data(contentsOf:file)==data,"original bytes preserved")
  check(try HealthOriginalGPXFingerprint.capture(backup) == .absent,"backup now absent")
  try other.write(to:file)
  check(verified.removalEvidence(verifiedArchiveFileNames:archive,documents:root,protectedSessionIDs:[],sessionStateVerified:true) == .unknown,"changed original cannot resolve rollback")
  try fm.removeItem(at:file)
  check(verified.removalEvidence(verifiedArchiveFileNames:[:],documents:root,protectedSessionIDs:[],sessionStateVerified:true) == .confirmedAbsentFromValidArchive,"known removed")
  check(decoded.removalEvidence(verifiedArchiveFileNames:[:],documents:root,protectedSessionIDs:[],sessionStateVerified:true) == .unknown,"legacy absence unknown")
  try Data().write(to:file); rejects("empty file"){_ = try HealthOriginalGPXFingerprint.capture(file)}; try fm.removeItem(at:file)
  try fm.createDirectory(at:file,withIntermediateDirectories:false); rejects("directory"){_ = try HealthOriginalGPXFingerprint.capture(file)}; try fm.removeItem(at:file)
  let absentIdentity = HealthOriginalRemovalIdentity(rideID: UUID(), gpxFileName: name, fingerprint: .absent)
  check(absentIdentity.isValid, "explicit absent proof valid")
  check(absentIdentity.removalEvidence(verifiedArchiveFileNames: [:], documents: root, protectedSessionIDs: [], sessionStateVerified: true) == .confirmedAbsentFromValidArchive, "confirmed absent path may resolve an explicit deletion")
  check(absentIdentity.removalEvidence(verifiedArchiveFileNames: [absentIdentity.rideID:name], documents: root, protectedSessionIDs: [], sessionStateVerified: true) == .unknown, "existing index without GPX is not restored")
  let badDigest = HealthOriginalGPXFingerprint(kind: .present, byteCount: 3, sha256: Data([1,2]))
  check(!badDigest.isValid, "short digest invalid")
  check(!HealthOriginalRemovalIdentity(rideID:id,gpxFileName:name,fingerprint:badDigest).isValid,"bad proof rejected")
  check(!HealthOriginalGPXFingerprint(kind:.absent,byteCount:3,sha256:nil).isValid,"absence may not contain size")
  check(!HealthOriginalGPXFingerprint(kind:.present,byteCount:HealthOriginalGPXFingerprint.maximumBytes+1,sha256:Data(repeating:1,count:32)).isValid,"oversized proof rejected")
  rejects("missing parent is not confirmed absence") { _ = try HealthOriginalGPXFingerprint.capture(root.appendingPathComponent("nonexistent/ride.gpx")) }
  precondition(fm.createFile(atPath:file.path,contents:Data([1])))
  let sparse = try FileHandle(forWritingTo:file)
  try sparse.truncate(atOffset:UInt64(HealthOriginalGPXFingerprint.maximumBytes+1)); try sparse.close()
  rejects("oversized file refused before read") { _ = try HealthOriginalGPXFingerprint.capture(file) }
  check((try fm.attributesOfItem(atPath:file.path)[.size] as? NSNumber)?.intValue==HealthOriginalGPXFingerprint.maximumBytes+1,"oversized file unchanged")
  try fm.removeItem(at:file)
  let dbURL=root.appendingPathComponent("rides.sqlite3"); var db:OpaquePointer?; precondition(sqlite3_open(dbURL.path,&db)==SQLITE_OK); guard let db else{fatalError()}; defer{sqlite3_close(db)}
  try HealthOriginalSamplesChunkTable.beginRemoval(db,identity:verified)
  check(try HealthOriginalSamplesChunkTable.pendingRemovalIdentities(db)==[verified],"SQLite durable fingerprint")
  rejects("legacy retry must not replace fingerprint"){try HealthOriginalSamplesChunkTable.beginRemoval(db,identity:decoded)}
  check(try HealthOriginalSamplesChunkTable.pendingRemovalIdentities(db)==[verified],"failed retry preserves fingerprint")
  try HealthOriginalSamplesChunkTable.resolveRemoval(db,identity:verified,evidence:.confirmedAbsentFromValidArchive)
  check(try HealthOriginalSamplesChunkTable.pendingRemovalIdentities(db).isEmpty,"verified removal clears intent")
  print("\(n)/\(n) GPX fingerprint, recovery and SQLite intent assertions passed")
 }
}
