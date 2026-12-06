// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Dispatch

func frame(_ n: UInt64) -> [N64FrameInput] {
    [.init(frame: n, player: 0, buttons: 0x80, stickX: -45, stickY: 64),
     .init(frame: n, player: 1, buttons: 0x40, stickX: 30, stickY: -50)]
}
let snapshot = Data([0,128,211,64,0,64,30,206])
precondition(N64FrameMailbox(playerCount: 1) == nil)
precondition(N64FrameMailbox(playerCount: 2, capacity: 0) == nil)
let box = N64FrameMailbox(playerCount: 2, capacity: 2)!
precondition(box.poll() == .waiting)
precondition(box.offer(frame(1)) == .invalid)
precondition(box.offer(frame(0)) == .accepted)
precondition(box.offer(frame(0)) == .invalid)
precondition(box.offer(frame(1)) == .accepted)
precondition(box.offer(frame(2)) == .full)
precondition(box.poll() == .frame(0, snapshot))
precondition(box.offer(frame(2)) == .accepted)
precondition(box.poll() == .frame(1, snapshot))
precondition(box.poll() == .frame(2, snapshot))
precondition(box.poll() == .waiting)
precondition(box.offer(frame(3)) == .accepted)
box.stop()
precondition(box.poll() == .stopped && box.offer(frame(4)) == .stopped)

let concurrent = N64FrameMailbox(playerCount: 2, capacity: 4)!
let done = DispatchGroup()
done.enter()
DispatchQueue.global().async {
    defer { done.leave() }
    for n in UInt64(0)..<200 {
        while true {
            let result = concurrent.offer([
                .init(frame: n, player: 0, buttons: 128, stickX: -45, stickY: 64),
                .init(frame: n, player: 1, buttons: 64, stickX: 30, stickY: -50)
            ])
            if result == .accepted { break }
            precondition(result == .full)
            Thread.sleep(forTimeInterval: 0.0005)
        }
    }
}
done.enter()
DispatchQueue.global().async {
    defer { done.leave() }
    var next: UInt64 = 0
    while next < 200 {
        switch concurrent.poll() {
        case .waiting: Thread.sleep(forTimeInterval: 0.0005)
        case .frame(let n, let bytes):
            precondition(n == next && bytes == snapshot)
            next += 1
        case .stopped: fatalError("unexpected stop")
        }
    }
}
precondition(done.wait(timeout: .now() + 10) == .success)
print("Frame mailbox tests passed: ordered bounded handoff, backpressure, cancellation and 200 concurrent frames")
