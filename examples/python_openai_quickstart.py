"""MachSTT Python Quickstart (OpenAI SDK Drop-In + 10ms Word Timestamps)."""

import os
import sys
from uuid import uuid4
from openai import OpenAI


def main() -> None:
    api_key = os.environ.get("MACHSTT_API_KEY")
    if not api_key or len(sys.argv) < 2:
        print("Usage: MACHSTT_API_KEY=sk_live_... python examples/python_openai_quickstart.py <audio_file>")
        sys.exit(1)

    client = OpenAI(
        api_key=api_key,
        base_url="https://api.machstt.com/v1",
    )

    with open(sys.argv[1], "rb") as f:
        tx = client.audio.transcriptions.create(
            model="mach-1-standard",
            file=f,
            response_format="verbose_json",
            timestamp_granularities=["word", "segment"],
            extra_headers={"Idempotency-Key": str(uuid4())},
            extra_body={"dictionary": ["MachSTT", "Mugen Studio"]},  # dictionary[] or a newline-separated string
        )

    print("Transcript:\n", tx.text)
    words = getattr(tx, "words", None) or []
    print(f"\nFirst {min(10, len(words))} word timestamps (10ms resolution):")
    for w in words[:10]:
        print(f"  [{w.start:6.2f}s -> {w.end:6.2f}s] {w.word}")


if __name__ == "__main__":
    main()
