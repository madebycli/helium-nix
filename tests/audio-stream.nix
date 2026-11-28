# Plays a WebAudio tone in headless Helium against a PulseAudio null sink and checks the stream
# properties. This guards the runtime library path: without libpulse.so.0 Helium falls back to ALSA
# and PipeWire shows "PipeWire ALSA [helium]" without an icon (see docs/RUNTIME.md).
{ pkgs, helium }:

pkgs.runCommand "helium-audio-stream"
  {
    nativeBuildInputs = [ pkgs.pulseaudio ];
  }
  ''
    set -euo pipefail
    export HOME="$TMPDIR/home" XDG_RUNTIME_DIR="$TMPDIR/run"
    mkdir -p "$HOME" "$XDG_RUNTIME_DIR"
    chmod 700 "$XDG_RUNTIME_DIR"

    pulseaudio --daemonize=no --exit-idle-time=-1 -n \
      --load="module-null-sink sink_name=nullsink" \
      --load="module-native-protocol-unix" \
      --log-target=stderr >"$TMPDIR/pulse.log" 2>&1 &
    pulse=$!
    for _ in $(seq 50); do pactl info >/dev/null 2>&1 && break; sleep 0.2; done
    pactl info >/dev/null

    cat > "$TMPDIR/tone.html" <<'HTML'
    <script>
      const context = new AudioContext();
      const oscillator = context.createOscillator();
      oscillator.connect(context.destination);
      oscillator.start();
    </script>
    HTML

    ${helium}/bin/helium --headless=new --no-sandbox --disable-gpu \
      --autoplay-policy=no-user-gesture-required \
      --user-data-dir="$TMPDIR/profile" "file://$TMPDIR/tone.html" >"$TMPDIR/helium.log" 2>&1 &
    browser=$!

    found=""
    for _ in $(seq 150); do
      if pactl list sink-inputs | grep -q 'application.name = "Helium"'; then
        found=1
        break
      fi
      sleep 0.2
    done
    pactl list sink-inputs > "$TMPDIR/sink-inputs.txt" || true
    kill "$browser" "$pulse" 2>/dev/null || true

    if [ -z "$found" ]; then
      echo "Helium did not open a PulseAudio stream. Sink inputs:" >&2
      cat "$TMPDIR/sink-inputs.txt" >&2
      tail -n 40 "$TMPDIR/helium.log" >&2
      exit 1
    fi
    grep -q 'application.icon_name = "helium"' "$TMPDIR/sink-inputs.txt"
    cp "$TMPDIR/sink-inputs.txt" "$out"
  ''
