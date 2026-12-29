#!/usr/bin/env python3
"""Generate narration audio (MP3) and subtitles (VTT) from story.json using edge-tts."""

import argparse
import json
import subprocess
import sys
from pathlib import Path


def extract_narration(story: dict) -> str:
    """Extract full narration text from story.json."""
    if isinstance(story.get("narration"), str) and story["narration"].strip():
        return story["narration"].strip()

    scenes = story.get("scenes", [])
    parts = [
        scene["narration"].strip()
        for scene in scenes
        if isinstance(scene, dict) and isinstance(scene.get("narration"), str) and scene["narration"].strip()
    ]
    return " ".join(parts)


def main() -> int:
    parser = argparse.ArgumentParser(description="Generate TTS audio and VTT subtitles from story.json")
    parser.add_argument("--story", default="story.json", help="Path to story.json")
    parser.add_argument("--audio", default="build/narration.mp3", help="Output MP3 path")
    parser.add_argument("--subtitles", default="build/subtitles.vtt", help="Output VTT path")
    parser.add_argument("--default-voice", default="id-ID-ArdiNeural", help="Fallback edge-tts voice")
    args = parser.parse_args()

    story_path = Path(args.story)
    if not story_path.exists():
        print(f"Error: {story_path} not found", file=sys.stderr)
        return 1

    story = json.loads(story_path.read_text(encoding="utf-8"))
    text = extract_narration(story)
    if not text:
        print("Error: No narration text found in story.json", file=sys.stderr)
        return 1

    voice = story.get("voice") or args.default_voice
    audio_path = Path(args.audio)
    subtitles_path = Path(args.subtitles)
    audio_path.parent.mkdir(parents=True, exist_ok=True)
    subtitles_path.parent.mkdir(parents=True, exist_ok=True)

    cmd = [
        sys.executable,
        "-m",
        "edge_tts",
        "--voice",
        voice,
        "--text",
        text,
        "--write-media",
        str(audio_path),
        "--write-subtitles",
        str(subtitles_path),
    ]
    print(f"Running edge-tts (voice={voice})...")
    result = subprocess.run(cmd, check=False)
    if result.returncode != 0:
        # Fallback to edge-tts binary directly if module invocation failed
        fallback_cmd = [
            "edge-tts",
            "--voice",
            voice,
            "--text",
            text,
            "--write-media",
            str(audio_path),
            "--write-subtitles",
            str(subtitles_path),
        ]
        result = subprocess.run(fallback_cmd, check=False)
    return result.returncode


if __name__ == "__main__":
    raise SystemExit(main())
