/**
 * MachSTT TypeScript / Node.js Quickstart (OpenAI SDK Drop-In + 10ms Word Timestamps)
 *
 * Usage:
 *   MACHSTT_API_KEY=sk_live_... npx tsx examples/typescript_openai_quickstart.ts ./sample.m4a
 */
import fs from "node:fs";
import OpenAI from "openai";

async function main(): Promise<void> {
  const apiKey = process.env.MACHSTT_API_KEY;
  const audioPath = process.argv[2];
  if (!apiKey || !audioPath) {
    console.error(
      "Usage: MACHSTT_API_KEY=sk_live_... npx tsx examples/typescript_openai_quickstart.ts <audio_file>",
    );
    process.exit(1);
  }

  const client = new OpenAI({
    apiKey,
    baseURL: "https://api.machstt.com/v1",
  });

  const tx = await client.audio.transcriptions.create({
    model: "cohere-transcribe-2-nano",
    file: fs.createReadStream(audioPath),
    response_format: "verbose_json",
    timestamp_granularities: ["word", "segment"],
  });

  console.log("Transcript:", tx.text);
  console.log("Segments:", tx.segments?.slice(0, 3));
  console.log("Words:", tx.words?.slice(0, 10));
}

void main();
