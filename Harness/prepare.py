"""Adds the probe and the touch test to the project, on the build machine only."""
import re, pathlib
p = pathlib.Path("Tracking/project.yml"); s = p.read_text()
s = s.replace("      - TrackingApp.swift\n", "      - TrackingApp.swift\n      - ../Harness/MotionProbe.swift\n      - ../Harness/Pictures.swift\n", 1)
s = s.replace("schemes:\n", """  Touches:
    type: bundle.ui-testing
    platform: iOS
    sources: [../Harness/UITests]
    dependencies:
      - target: KeepsakeTracking
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: org.keepsake.local-tracking.touches
        TEST_TARGET_NAME: KeepsakeTracking
        CLANG_ENABLE_MODULES: YES
schemes:
  Touches:
    build:
      targets:
        KeepsakeTracking: all
        Touches: [test]
    test:
      targets: [Touches]
""", 1)
p.write_text(s)
a = pathlib.Path("Tracking/TrackingApp.swift"); t = a.read_text()
assert "phoneTest.attach(tracker)" in t
a.write_text(t.replace("        phoneTest.attach(tracker)\n", "        phoneTest.attach(tracker)\n        MotionProbe.start()\n        if UserDefaults.standard.bool(forKey: \"pictures\") { Task { await Pictures.make() } }\n", 1))

p = pathlib.Path("Tracking/Screens/Panel.swift") if "pathlib" in globals() else a.parent / "Screens/Panel.swift"
t = p.read_text()
t = t.replace("        let move = pan.translation(in: view), speed = pan.velocity(in: view)\n        if isSideways {", "        let move = pan.translation(in: view), speed = pan.velocity(in: view)\n        MotionProbe.say(\"drag\\(pan.state.rawValue):\\(Int(move.y)):\\(Int(speed.y)):\\(isSideways ? 1 : 0):\\(held == nil ? 0 : 1)\")\n        if isSideways {", 1)
t = t.replace("        guard size != .zero else { return }\n        held = nil\n", "        guard size != .zero else { return }\n        held = nil\n        MotionProbe.say(\"settle>\\(Int(heights[panel.stop]))\")\n", 1)
t = t.replace("    private func finish(_ move: CGPoint, _ speed: CGPoint) {\n", "    private func finish(_ move: CGPoint, _ speed: CGPoint) {\n        MotionProbe.say(\"missed:\\(Int(move.y)):\\(Int(speed.y))\")\n", 1)
assert t.count("MotionProbe.say") == 3
p.write_text(t)
