#!/usr/bin/env python3
"""Generate speaker-specific dialogue, a synchronized timeline and combined audio."""
import argparse
import json
import random
import subprocess
import sys
import time
from pathlib import Path


def run(cmd):
    subprocess.run(cmd, check=True)


def stamp(seconds):
    ms = round(seconds * 1000)
    return f"{ms // 3600000:02}:{ms // 60000 % 60:02}:{ms // 1000 % 60:02}.{ms % 1000:03}"


def generate_clip(text, voice, clip):
    for attempt in range(1, 6):
        try:
            run([sys.executable, "-m", "edge_tts", "--voice", voice, "--text", text, "--write-media", str(clip)])
            return
        except subprocess.CalledProcessError as exc:
            print(f"edge_tts attempt {attempt}/5 failed: {exc}", file=sys.stderr, flush=True)
            if attempt < 5:
                time.sleep(random.uniform(2, 4))

    print("edge_tts failed after 5 attempts; falling back to gTTS (id)", file=sys.stderr, flush=True)
    from gtts import gTTS

    gTTS(text=text, lang="id").save(str(clip))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--story", default="story.json")
    parser.add_argument("--audio", default="build/narration.mp3")
    parser.add_argument("--subtitles", default="build/subtitles.vtt")
    parser.add_argument("--default-voice", default="id-ID-ArdiNeural")
    args = parser.parse_args()
    story = json.loads(Path(args.story).read_text(encoding="utf-8"))
    scenes = story.get("scenes", [])
    if not scenes:
        raise ValueError("story.json must contain scenes")
    characters = {c["id"]: c for c in story.get("characters", [])}
    audio = Path(args.audio)
    audio.parent.mkdir(parents=True, exist_ok=True)
    Path(args.subtitles).parent.mkdir(parents=True, exist_ok=True)
    scene_dir = audio.parent / "scenes"
    scene_dir.mkdir(parents=True, exist_ok=True)
    manifest = {"scenes": [], "duration": 0}
    cues = ["WEBVTT\n"]
    inputs, filters = [], []
    for i, scene in enumerate(scenes):
        if i:
            time.sleep(1.5)
        text = (scene.get("dialogue") or scene.get("subtitle") or scene.get("narration") or "").strip()
        if not text:
            raise ValueError(f"Scene {i + 1} has no dialogue")
        character = characters.get(scene.get("speaker"), {})
        identity = " ".join(str(x) for x in (character.get("gender", ""), character.get("name", ""), scene.get("speaker", ""), scene.get("speakerName", ""))).lower()
        female = any(x in identity for x in ("female", "wanita", "perempuan", "ibu", "bu ", "mbak", "rina")) and "male" != identity.strip()
        voice = character.get("voice") or ("id-ID-GadisNeural" if female else args.default_voice)
        clip = scene_dir / f"scene_{i + 1:03}.mp3"
        print(f"Scene {i + 1}: {scene.get('speaker')} / {voice}", flush=True)
        generate_clip(text, voice, clip)
        decoded = clip.with_suffix(".wav")
        run(["ffmpeg", "-y", "-i", str(clip), "-ar", "44100", "-ac", "2", "-c:a", "pcm_s16le", str(decoded)])
        duration = float(subprocess.check_output(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "default=noprint_wrappers=1:nokey=1", str(decoded)], text=True).strip())
        # A short pause gives each line room to finish before the next cut.
        scene_duration = duration + 0.35
        start = manifest["duration"]
        manifest["scenes"].append({"id": scene.get("id"), "speaker": scene.get("speaker"), "text": text, "voice": voice, "audioDuration": duration, "duration": scene_duration, "start": start})
        manifest["duration"] += scene_duration
        cues.append(f"{stamp(start)} --> {stamp(start + duration)}\n{text}\n")
        inputs.extend(["-i", str(decoded)])
        filters.append(f"[{i}:a]aresample=44100,aformat=sample_fmts=fltp:channel_layouts=stereo,apad=pad_dur=0.35[a{i}]")
    filters.append("".join(f"[a{i}]" for i in range(len(scenes))) + f"concat=n={len(scenes)}:v=0:a=1[out]")
    run(["ffmpeg", "-y", *inputs, "-filter_complex", ";".join(filters), "-map", "[out]", "-c:a", "libmp3lame", "-q:a", "2", str(audio)])
    Path(args.subtitles).write_text("\n".join(cues), encoding="utf-8")
    (audio.parent / "timing.json").write_text(json.dumps(manifest, ensure_ascii=False, indent=2), encoding="utf-8")
    print(f"Saved {audio} and timing manifest ({manifest['duration']:.2f}s)")


if __name__ == "__main__":
    main()
