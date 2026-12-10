import Foundation
@main enum SelfTest {
 static func main() {
  var n = 0
  func check(_ actual: Bool, _ why: String) { precondition(actual, why); n += 1 }
  let a = UUID(), b = UUID()
  var p = ArchiveForegroundRetryPolicy()
  p.context(owner:a,pending:true,foreground:true,now:0)
  let initial = p.begin(owner:a,trigger:.automaticEvent,now:0)!
  check(p.begin(owner:a,trigger:.explicitUser,now:0) == nil,"serialized")
  p.complete(initial,outcome:.transientStorageFailure,pending:true,now:0)
  let first = p.ticket!
  check(first.due == 5,"first due")
  p.context(owner:a,pending:true,foreground:true,now:2)
  check(p.ticket == first,"throttled foreground must not rearm")
  check(p.begin(owner:a,trigger:.automaticEvent,now:2) == nil,"no GPS bypass")
  check(p.begin(owner:a,trigger:.timer(first),now:4.999) == nil,"early timer")
  let retry1 = p.begin(owner:a,trigger:.timer(first),now:5)!
  check(p.begin(owner:a,trigger:.timer(first),now:5) == nil,"duplicate")
  check(p.begin(owner:a,trigger:.automaticEvent,now:5) == nil,"GPS cannot race timer")
  p.complete(retry1,outcome:.transientStorageFailure,pending:true,now:5)
  let second = p.ticket!
  check(second.due == 15,"backoff")
  p.complete(initial,outcome:.unsafeOrUnclassified,pending:true,now:6)
  check(p.ticket == second,"stale completion ignored")
  check(p.begin(owner:a,trigger:.timer(first),now:15) == nil,"stale timer")
  let retry2 = p.begin(owner:a,trigger:.timer(second),now:15)!
  check(p.automaticRetries == 2,"no GPS recovery after storage returns t8")
  p.complete(retry2,outcome:.saved,pending:false,now:15)
  check(p.ticket == nil && p.stopped,"stop after commit")
  p.context(owner:b,pending:true,foreground:true,now:16)
  check(!p.stopped && p.automaticRetries == 0,"new owner")
  let b1 = p.begin(owner:b,trigger:.automaticEvent,now:16)!
  p.complete(b1,outcome:.transientStorageFailure,pending:true,now:16)
  let third = p.ticket!
  p.context(owner:b,pending:true,foreground:false,now:17)
  check(p.ticket == nil && p.begin(owner:b,trigger:.timer(third),now:21) == nil,"background cancellation")
  check(p.begin(owner:b,trigger:.automaticEvent,now:21) == nil,"no background pending retry")
  p.context(owner:b,pending:true,foreground:true,now:22)
  let fourth = p.ticket!
  check(fourth.generation != third.generation && fourth.due == third.due,"resume with old budget and new token")
  check(p.begin(owner:b,trigger:.timer(third),now:22) == nil,"old callback on resume")
  p.context(owner:a,pending:true,foreground:true,now:23)
  check(p.begin(owner:b,trigger:.timer(fourth),now:27) == nil,"owner changed")
  let hard = p.begin(owner:a,trigger:.automaticEvent,now:28)!
  p.complete(hard,outcome:.unsafeOrUnclassified,pending:true,now:28)
  check(p.ticket == nil && p.stopped,"hard failure")
  check(p.begin(owner:a,trigger:.automaticEvent,now:29) == nil,"no automatic revival")
  let manual = p.begin(owner:a,trigger:.explicitUser,now:30)!
  p.complete(manual,outcome:.transientStorageFailure,pending:true,now:30)
  check(p.ticket?.due == 35,"explicit reset")
  var t = 30.0
  for delay in ArchiveForegroundRetryPolicy.delays {
    t += delay
    let job = p.ticket!
    check(job.due == t,"due at backoff")
    let claimed = p.begin(owner:a,trigger:.automaticEvent,now:t)!
    check(p.begin(owner:a,trigger:.timer(job),now:t) == nil,"event consumes timer slot")
    p.complete(claimed,outcome:.transientStorageFailure,pending:true,now:t)
  }
  check(p.automaticRetries == 5 && p.ticket == nil && p.stopped,"budget exhausted")
  for i in 1...600 {
    check(p.begin(owner:a,trigger:.automaticEvent,now:t+Double(i)/10) == nil,"600 later GPS events cannot exceed budget")
  }
  t += 61
  let manual2 = p.begin(owner:a,trigger:.explicitUser,now:t)!
  p.complete(manual2,outcome:.transientStorageFailure,pending:true,now:t)
  check(p.ticket != nil,"manual retry remains")
  p.context(owner:nil,pending:false,foreground:true,now:t+1)
  check(p.ticket == nil,"reset cancels")
  var q = ArchiveForegroundRetryPolicy()
  q.context(owner:a,pending:true,foreground:true,now:10)
  let qa = q.begin(owner:a,trigger:.automaticEvent,now:10)!
  q.complete(qa,outcome:.transientStorageFailure,pending:true,now:10)
  check(q.begin(owner:a,trigger:.timer(q.ticket!),now:9) == nil,"clock rewind")
  check(q.ticket == nil && q.stopped,"clock fail closed")
  var r = ArchiveForegroundRetryPolicy()
  r.context(owner:a,pending:false,foreground:false,now:0)
  let rollover = r.begin(owner:a,trigger:.automaticEvent,now:0)!
  r.complete(rollover,outcome:.transientStorageFailure,pending:true,now:0)
  check(r.ticket == nil,"normal background day rollover allowed, no pending background timer")
  r.context(owner:a,pending:true,foreground:true,now:8)
  check(r.ticket?.due == 5,"foreground recovery schedules overdue attempt")
  let pending = r.begin(owner:a,trigger:.automaticEvent,now:8)!
  r.context(owner:b,pending:true,foreground:true,now:9)
  r.complete(pending,outcome:.transientStorageFailure,pending:true,now:10)
  check(r.ticket == nil && r.owner == b,"old attempt cannot schedule for new owner")
  check(r.begin(owner:a,trigger:.automaticEvent,now:10) == nil,"foreign event")
  print("\(n)/\(n) foreground retry policy assertions passed")
 }
}
