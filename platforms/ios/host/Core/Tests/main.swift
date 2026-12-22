// ios-core-test: the Swift core on Linux. Run from the repository root.
import Foundation

wireTests()
replayTests()
animTests()
caseTests()
playTests()
stackCaseTests()
liveTests()
navTests()
print("\(checks) checks, \(failures) failures")
exit(failures == 0 ? 0 : 1)
