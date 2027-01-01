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
