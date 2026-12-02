{ pkgs, palette }:
let
  hyprctl = pkgs.writeScriptBin "hyprctl" ''
    #!${pkgs.python3}/bin/python3
    import fcntl
    import json
    import os
    import sys
    from pathlib import Path

    root = Path(os.environ["SPECIAL_TEST_STATE"])
    command = sys.argv[1]
    with (root / "server.lock").open("w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        state = json.loads((root / "server.json").read_text())
        failure = state.get("fail", {}).get(command)
        if failure:
            print("unknown request" if failure == "text" else "{}")
            raise SystemExit(0 if failure != "exit" else 1)
        if command == "clients":
            print(json.dumps([{"class": "test-overlay", "address": "0x1"}] if state["window"] else []))
        elif command == "monitors":
            print(json.dumps([{"focused": True, "specialWorkspace": {
                "name": "special:test" if state["shown"] else ""
            }}]))
            if state.pop("map_after_query", False):
                state["window"] = True
                state["shown"] = True
                state["query_map_race"] = True
        elif command == "dispatch":
            if "toggle_special" in sys.argv[2]:
                state["shown"] = not state["shown"]
                state["toggles"] += 1
            else:
                if state.get("focus_gate"):
                    with (root / "focus-ready").open("w") as ready:
                        ready.write("ready\n")
                    with (root / "focus-release").open() as gate:
                        gate.read(1)
                state["focuses"] += 1
            print("ok")
        elif command == "map":
            state["window"] = True
            state["shown"] = True
        elif command == "map-silent":
            state["window"] = True
        elif command == "launch":
            state["launches"] += 1
            state["launch_was_shown"] = state["shown"]
        else:
            raise SystemExit("Unexpected mock request")
        (root / "server.json").write_text(json.dumps(state))
  '';
  launch = pkgs.writeScript "special-test-launch" ''
    #!${pkgs.python3}/bin/python3
    import os
    import subprocess
    from pathlib import Path

    for fd in [8, 9]:
        try:
            os.fstat(fd)
        except OSError:
            continue
        raise SystemExit("Launcher inherited a controller lock")
    root = Path(os.environ["SPECIAL_TEST_STATE"])
    subprocess.run(["${hyprctl}/bin/hyprctl", "launch"], check=True)
    if os.environ["SPECIAL_LAUNCH_MODE"] == "never":
        raise SystemExit(0)
    if os.environ["SPECIAL_LAUNCH_MODE"] == "manual":
        with (root / "ready").open("w") as ready:
            ready.write("ready\n")
        with (root / "map").open() as gate:
            action = gate.read(1)
            if action == "q":
                raise SystemExit(0)
            if action == "s":
                subprocess.run(["${hyprctl}/bin/hyprctl", "map-silent"], check=True)
                raise SystemExit(0)
    if os.environ["SPECIAL_LAUNCH_MODE"] == "silent":
        subprocess.run(["${hyprctl}/bin/hyprctl", "map-silent"], check=True)
        raise SystemExit(0)
    subprocess.run(["${hyprctl}/bin/hyprctl", "map"], check=True)
  '';
  flock = pkgs.writeShellScriptBin "flock" ''
    if [ "$*" = 8 ] && [ -e "$SPECIAL_TEST_STATE/notify-lock" ]; then
      printf 'ready\n' > "$SPECIAL_TEST_STATE/lock-ready"
    fi
    if [ "$*" = "-E 75 -n 9" ] && [ -n "''${SPECIAL_FLOCK_FAILURE:-}" ]; then
      exit 42
    fi
    if [ "$*" = "-u 8" ] && [ -n "''${SPECIAL_UNLOCK_FAILURE:-}" ] && [ ! -e "$SPECIAL_TEST_STATE/unlock-failed" ]; then
      ${pkgs.coreutils}/bin/touch "$SPECIAL_TEST_STATE/unlock-failed"
      exit 42
    fi
    ${pkgs.util-linux}/bin/flock "$@"
    status=$?
    if [ "$*" = "-E 75 -n 9" ]; then
      printf '%s\n' "$status" >> "$SPECIAL_TEST_STATE/leadership"
    elif [ "$*" = "-u 8" ]; then
      ${pkgs.coreutils}/bin/sleep 0.03
    fi
    exit "$status"
  '';
  toggle =
    (import ../home/special-toggle.nix {
      inherit palette;
      pkgs = pkgs // {
        hyprland = hyprctl;
        util-linux = flock;
      };
    }).mkSpecialToggle
      {
        class = "test-overlay";
        workspace = "test";
        launchCmd = "${pkgs.python3}/bin/python3 ${launch}";
      };
in
pkgs.runCommand "special-toggle-check" { nativeBuildInputs = [ pkgs.python3 ]; } ''
  export toggle=${toggle}
  python - <<'PY'
  import fcntl
  import json
  import os
  import select
  import subprocess
  import tempfile
  from pathlib import Path

  def fixture(window=False, shown=False, fail=None, mode="fast"):
      root = Path(tempfile.mkdtemp(dir=os.environ["TMPDIR"]))
      initial = dict(window=window, shown=shown, toggles=0, focuses=0, launches=0, fail=fail or {})
      (root / "server.json").write_text(json.dumps(initial))
      runtime = root / "runtime"
      runtime.mkdir()
      env = dict(os.environ, XDG_RUNTIME_DIR=str(runtime),
                 SPECIAL_TEST_STATE=str(root), SPECIAL_LAUNCH_MODE=mode)
      return root, env

  def state(root):
      with (root / "server.lock").open("w") as lock:
          fcntl.flock(lock, fcntl.LOCK_EX)
          return json.loads((root / "server.json").read_text())

  def configure(root, **changes):
      with (root / "server.lock").open("w") as lock:
          fcntl.flock(lock, fcntl.LOCK_EX)
          current = json.loads((root / "server.json").read_text())
          current.update(changes)
          (root / "server.json").write_text(json.dumps(current))

  def start(env):
      return subprocess.Popen([os.environ["toggle"]], env=env,
                              stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

  def finish(process, success=True):
      result = process.wait(timeout=30)
      assert (result == 0) == success, result

  for mode in ["fast", "silent"]:
      root, env = fixture(mode=mode)
      finish(start(env))
      current = state(root)
      assert current["shown"] and current["window"] and not current["launch_was_shown"], current
      assert current["launches"] == 1 and current["focuses"] == 1, current
      assert current["toggles"] == (1 if mode == "silent" else 0), current
      finish(start(env))
      assert not state(root)["shown"]
      finish(start(env))
      assert state(root)["shown"] and state(root)["launches"] == 1

  for presses, expected in [(1, False), (2, True)]:
      root, env = fixture(mode="manual")
      os.mkfifo(root / "ready")
      os.mkfifo(root / "map")
      ready = os.open(root / "ready", os.O_RDWR | os.O_NONBLOCK)
      gate = os.open(root / "map", os.O_RDWR)
      try:
          leader = start(env)
          assert select.select([ready], [], [], 5)[0], "Launcher did not reach its gate"
          os.read(ready, 1024)
          for _ in range(presses):
              finish(start(env))
          os.write(gate, b"m")
          finish(leader)
          current = state(root)
          assert current["shown"] == expected and current["launches"] == 1, current
          assert current["focuses"] == int(expected), current
          finish(start(env))
          assert state(root)["shown"] != expected
      finally:
          os.close(ready)
          os.close(gate)

  root, env = fixture(mode="manual")
  os.mkfifo(root / "ready")
  os.mkfifo(root / "map")
  ready = os.open(root / "ready", os.O_RDWR | os.O_NONBLOCK)
  gate = os.open(root / "map", os.O_RDWR)
  try:
      leader = start(env)
      assert select.select([ready], [], [], 5)[0]
      os.read(ready, 1024)
      finish(start(env))
      assert not state(root)["shown"]
      configure(root, map_after_query=True)
      finish(start(env))
      os.write(gate, b"s")
      finish(leader)
      current = state(root)
      assert current["shown"] and current["query_map_race"], current
      assert current["focuses"] == 1 and current["launches"] == 1, current
  finally:
      os.close(ready)
      os.close(gate)

  for endpoint in ["monitors", "clients", "dispatch"]:
      for failure in ["text", "json", "exit"]:
          root, env = fixture(window=(endpoint == "dispatch"), fail={endpoint: failure})
          finish(start(env), success=False)
          current = state(root)
          assert current["toggles"] == 0 and current["launches"] == 0, current

  root, env = fixture(window=True)
  lock_path = Path(env["XDG_RUNTIME_DIR"]) / "special-toggle-test"
  lock_path.mkdir()
  with (lock_path / "launch.lock").open("w") as lock:
      fcntl.flock(lock, fcntl.LOCK_EX)
      (lock_path / "intent").write_text("invalid\n")
      finish(start(env), success=False)
  assert state(root)["toggles"] == 0
  finish(start(env))
  assert state(root)["shown"] and state(root)["focuses"] == 1

  root, env = fixture(window=True)
  configure(root, focus_gate=True)
  handles = {}
  for name in ["focus-ready", "focus-release", "lock-ready"]:
      os.mkfifo(root / name)
      handles[name] = os.open(root / name, os.O_RDWR | os.O_NONBLOCK)
  try:
      leader = start(env)
      assert select.select([handles["focus-ready"]], [], [], 5)[0]
      os.read(handles["focus-ready"], 1024)
      (root / "notify-lock").touch()
      follower = start(env)
      assert select.select([handles["lock-ready"]], [], [], 5)[0]
      os.read(handles["lock-ready"], 1024)
      os.write(handles["focus-release"], b"m")
      finish(leader)
      finish(follower)
      assert not state(root)["shown"]
      assert (root / "leadership").read_text().splitlines() == ["0", "0"]
  finally:
      for fd in handles.values():
          os.close(fd)

  root, env = fixture()
  env["SPECIAL_FLOCK_FAILURE"] = "1"
  finish(start(env), success=False)
  assert state(root)["toggles"] == 0 and state(root)["launches"] == 0

  root, env = fixture()
  env["SPECIAL_UNLOCK_FAILURE"] = "1"
  finish(start(env), success=False)
  assert state(root)["launches"] == 0 and not state(root)["shown"]
  del env["SPECIAL_UNLOCK_FAILURE"]
  finish(start(env))
  assert state(root)["shown"] and state(root)["launches"] == 1

  root, env = fixture(mode="never")
  finish(start(env))
  current = state(root)
  assert not current["shown"] and not current["window"] and current["focuses"] == 0, current
  env["SPECIAL_LAUNCH_MODE"] = "fast"
  finish(start(env))
  assert state(root)["shown"] and state(root)["launches"] == 2
  print("PASS: special-workspace launch ordering, pending intent, handoff and IPC failures")
  PY
  touch "$out"
''
