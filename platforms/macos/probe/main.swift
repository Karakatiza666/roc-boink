// T4f probe: a running NSApplication; an NSTimer's callbacks resume one fiber task at a
// time (platforms/dvui/host/fiber.zig, aarch64 switch). 100 tasks of 8 yields each. The
// task calls back into Swift on its own stack (Foundation, an autorelease pool) and
// yields from a Swift frame. Step and time limits: it cannot hang. Exit 0 = pass.
import AppKit

let tasks = 100
let steps: Int32 = 8
var done = 0
var running = false
var ticks = 0
var failures = 0
var callbacks = 0
var yieldsInSwift = 0
var callbackOnFiberOK = true
let started = DispatchTime.now()

func fail(_ msg: String, _ code: Int32) -> Never {
    print("PROBE FAIL: \(msg)")
    fflush(stdout)
    exit(code)
}

probe_set_cb { step in
    callbacks += 1
    probe_note_sp()
    autoreleasepool {
        // Foundation on the fiber stack: the allocator, the objc runtime, a lazy bind.
        let s = NSString(format: "step %d of the fiber", step)
        let a = NSArray(array: [s, NSNumber(value: step), NSDate()])
        let d = try? JSONSerialization.data(withJSONObject: ["k": "v", "n": Int(step)])
        if a.count != 3 || d == nil || !NSApp.isRunning { callbackOnFiberOK = false }
    }
    if step % 2 == 0 {
        yieldsInSwift += 1
        probe_yield() // the yield is called from a Swift frame on the fiber stack
    }
}

func tick(_ timer: Timer) {
    ticks += 1
    if ticks > 5000 { fail("step limit (5000 ticks)", 3) }
    if done == tasks {
        var st = [UInt64](repeating: 0, count: 4)
        probe_stats(&st)
        var ns: Int64 = 0
        let rounds: Int64 = 1_000_000
        if probe_bench(rounds, &ns) != 0 { fail("bench", 4) }
        let wall = Double(DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1e6
        print("PROBE OK: \(done) tasks x \(steps) yields, ticks=\(ticks) resumes=\(st[2]) callbacks=\(callbacks) swift-yields=\(yieldsInSwift) stacks-mapped=\(st[3])")
        print("PROBE stack: size=\(st[1]) used-max=\(st[0]) bytes (\(st[0] / 1024) KiB)")
        print(String(format: "PROBE switch: %.1f ns per switch (%d round trips), wall %.0f ms", Double(ns) / Double(rounds * 2), rounds, wall))
        fflush(stdout)
        exit(failures == 0 && callbackOnFiberOK ? 0 : 5)
    }
    if !running {
        if probe_start(steps) != 0 { fail("probe_start", 6) }
        running = true
    }
    let r = probe_resume()
    if r < 0 { fail("probe_resume \(r)", 7) }
    if r == 1 {
        if probe_finish() != 1 { failures += 1; fail("task \(done) checks", 8) }
        running = false
        done += 1
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
Timer.scheduledTimer(withTimeInterval: 0.001, repeats: true, block: tick)
Timer.scheduledTimer(withTimeInterval: 30, repeats: false) { _ in fail("time limit (30 s)", 9) }
app.run()
