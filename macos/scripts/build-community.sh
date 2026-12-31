#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
ref="$1"
test "$(git -C "$ref" rev-parse HEAD)" = a6ed5a5a11cfb96781151e90af86d7cea202bf7e
git -C "$ref" diff --exit-code HEAD -- Sources
src="$ref/Sources"
vad="$src/SpeechVAD"
out=build/community
mkdir -p "$out"
# Extract only the offline pipeline and the shared result types from the pinned source.
sed -n '230,246p' "$src/AudioCommon/Protocols.swift" > "$out/Types.swift"
sed -n '44,57p' "$vad/DiarizationPipeline.swift" >> "$out/Types.swift"
sed '/^import AudioCommon/d; /    \/\/\/ Download and load/,/    \/\/\/ Load a previously/d; /let samples = DiarizationHelpers.resample(/,/^        )/c\
        precondition(sampleRate == Community1Config.sampleRate)\
        let samples = audio
' "$vad/Community1DiarizationPipeline.swift" > "$out/Pipeline.swift"
# Drain input and output arrays created outside the upstream prediction pools on each chunk.
sed -E '/^import AudioCommon/d
    /^    func (segment|embed)\(/,/^    }$/ {
        /^    func /a\
        return try autoreleasepool {
        /^    }$/i\
        }
    }' "$vad/Community1CoreML.swift" > "$out/Models.swift"
test "$(grep -c 'return try autoreleasepool' "$out/Models.swift")" = 2
sed '/^import AudioCommon/d; /    \/\/\/ Resample audio/,$d' "$vad/DiarizationHelpers.swift" > "$out/Helpers.swift"
echo '}' >> "$out/Helpers.swift"
cp scripts/CommunityBench.swift "$out/main.swift"
swiftc -O -target arm64-apple-macosx15.0 "$out"/*.swift native/Sources/RavaaKit/WAV.swift \
    "$src/AudioCommon/CoreMLComputeUnits.swift" "$vad/Community1Clustering.swift" \
    "$vad/Community1Configuration.swift" -o "$out/diarize"
