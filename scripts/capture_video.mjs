import fs from 'node:fs';
import path from 'node:path';
import { chromium } from 'playwright';
import { spawnSync } from 'node:child_process';

const STORY_PATH = process.env.STORY_PATH || 'story.json';
const SCENE_URL = process.env.SCENE_URL || 'http://127.0.0.1:4173';
const OUTPUT_DIR = process.env.VIDEO_TEMP_DIR || 'build/playwright-video';
const OUTPUT_WEBM = process.env.OUTPUT_WEBM || 'build/raw_video.webm';
const WIDTH = Number.parseInt(process.env.VIDEO_WIDTH || '1280', 10);
const HEIGHT = Number.parseInt(process.env.VIDEO_HEIGHT || '720', 10);
const DURATION_MS = Number.parseInt(process.env.DURATION_MS || '0', 10);

function getDurationMs() {
  if (DURATION_MS > 0) return DURATION_MS;
  const timingPath = process.env.TIMING_PATH || 'build/timing.json';
  if (fs.existsSync(timingPath)) {
    const timing = JSON.parse(fs.readFileSync(timingPath, 'utf8'));
    const story = JSON.parse(fs.readFileSync(STORY_PATH, 'utf8'));
    if (timing.scenes.length !== story.scenes.length || timing.scenes.some((t, i) => t.id !== story.scenes[i].id || t.speaker !== story.scenes[i].speaker || t.text !== (story.scenes[i].dialogue || story.scenes[i].subtitle || story.scenes[i].narration))) throw new Error('Timing manifest is stale; regenerate dialogue audio.');
    return Math.ceil(timing.duration * 1000);
  }
  if (fs.existsSync(STORY_PATH)) {
    const story = JSON.parse(fs.readFileSync(STORY_PATH, 'utf8'));
    if (typeof story.durationSeconds === 'number' && story.durationSeconds > 0) {
      return Math.ceil(story.durationSeconds * 1000);
    }
    if (Array.isArray(story.scenes)) {
      const total = story.scenes.reduce((sum, s) => sum + (Number(s.duration) || 0), 0);
      if (total > 0) return Math.ceil(total * 1000);
    }
  }
  return 15000;
}

async function main() {
  const durationMs = getDurationMs();
  fs.mkdirSync(OUTPUT_DIR, { recursive: true });
  fs.mkdirSync(path.dirname(OUTPUT_WEBM), { recursive: true });

  const browser = await chromium.launch({
    headless: true,
    args: [
      '--use-gl=angle',
      '--use-angle=swiftshader',
      '--enable-webgl',
      '--ignore-gpu-blocklist',
      '--no-sandbox',
    ],
  });

  try {
    const context = await browser.newContext({
      viewport: { width: WIDTH, height: HEIGHT },
      recordVideo: {
        dir: OUTPUT_DIR,
        size: { width: WIDTH, height: HEIGHT },
      },
    });

    const recordingStarted = Date.now();
    const page = await context.newPage();
    page.on('pageerror', (err) => console.error('[Three.js pageerror]', err.message));

    console.log(`Navigating to ${SCENE_URL} (${WIDTH}x${HEIGHT})...`);
    await page.goto(SCENE_URL, { waitUntil: 'networkidle', timeout: 30000 });

    await page.waitForFunction(() => window.__SCENE_READY__ === true, { timeout: 30000 });
    const offsetSeconds = (Date.now() - recordingStarted) / 1000;
    await page.evaluate(() => window.__START_SCENE__());

    console.log(`Recording Three.js scene for ${(durationMs / 1000).toFixed(2)}s...`);
    await page.waitForTimeout(durationMs);

    const video = page.video();
    await context.close();

    if (!video) {
      throw new Error('Playwright did not produce a video recording.');
    }

    const recordedPath = await video.path();
    const trim = spawnSync('ffmpeg', ['-y', '-ss', String(offsetSeconds), '-i', recordedPath,
      '-t', String(durationMs / 1000), '-an', '-c:v', 'libvpx-vp9', '-deadline', 'realtime', '-cpu-used', '6', OUTPUT_WEBM], { stdio: 'inherit' });
    if (trim.error || trim.status !== 0) throw trim.error || new Error('Could not trim the recording');
    console.log(`Saved raw video to ${OUTPUT_WEBM}`);
  } finally {
    await browser.close();
  }
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
