"""Isolate swift test from login credentials; never forward untrusted child output."""
import re
import subprocess
import sys
import tempfile
from pathlib import Path


def run(command):
    build = Path(".build")
    if build.is_symlink():
        return 1
    build.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=str(build.absolute())) as home:
        env = {"PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": home,
               "CFFIXED_USER_HOME": home, "TMPDIR": home + "/", "LC_ALL": "en_US.UTF-8"}
        with subprocess.Popen(command, env=env, start_new_session=True, stdin=subprocess.DEVNULL,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT) as proc:
            # Assertions, compiler diagnostics and even continuation lines may contain secrets.
            # Emit only source locations in this checkout, never the matched line.
            locations = {p.name.encode() for root in ("Sources", "Tests")
                         for p in Path(root).rglob("*.swift")}
            for line in proc.stdout:
                match = re.search(rb"/(\w+\.swift):(\d{1,6}):(?:\d+:)? (?:fatal )?error:", line)
                if match and match[1] in locations:
                    print("Test error at %s:%d" % (match[1].decode(), int(match[2])))
            status = proc.wait()
    print("swift test failed (output withheld)" if status else "swift test passed")
    return status


if __name__ == "__main__":
    try:
        sys.exit(run(["/usr/bin/swift", "test", "-j", "2", "--disable-automatic-resolution", *sys.argv[1:]]))
    except Exception:
        sys.exit("Could not run isolated tests")
