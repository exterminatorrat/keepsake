import json, os, subprocess, sys
folder, out = sys.argv[1:]
count = {}
for test in json.load(open(folder + "/manifest.json")):
    for a in test["attachments"]:
        file = a["exportedFileName"]
        if not file.endswith((".png", ".jpg", ".jpeg", ".heic")): continue
        name = a.get("suggestedHumanReadableName", file).split("_")[0]
        count[name] = count.get(name, 0) + 1
        subprocess.run(["sips", "-s", "format", "jpeg", "-s", "formatOptions", "80", "-Z", "1311", os.path.join(folder, file),
                        "--out", "%s.%s%s.jpg" % (out, name, "" if count[name] == 1 else "-%d" % count[name])], stdout=subprocess.DEVNULL)
