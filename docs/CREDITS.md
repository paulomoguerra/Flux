# Credits

[Paulo Mateus](https://github.com/paulomoguerra) created Flux. The app and its tests are distributed under the [MIT License](../LICENSE).

## Projects that inspired Flux

- [OpenSkydive](https://github.com/nafisfaysal/OpenSkydive) informed live speech recognition, overlay annotations and how to resolve a named control while a request is still coming in.
- [Freefall](https://github.com/walidboulanouar/freefall) informed local shortcuts and the distinction between showing a control and activating it.
- [Opensky](https://github.com/saadkamal/opensky) informed local visual pointing and measuring the effect of a spoken command in a practice window.

## Components

- [MLX Audio Swift](https://github.com/Blaizzy/mlx-audio-swift) provides local speech and audio inference. The [dependency lockfile](../Config/Package.resolved) lists the exact Swift package revisions.
- [Cua Driver](https://github.com/trycua/cua) is installed separately. It provides macOS window and control access.
- Local models may include [Silero VAD](https://github.com/snakers4/silero-vad), [Smart Turn](https://huggingface.co/pipecat-ai/smart-turn-v3) and [Qwen3-VL](https://huggingface.co/Qwen/Qwen3-VL-2B-Instruct).
- Speaker verification uses [SpeechBrain ECAPA-TDNN](https://huggingface.co/speechbrain/spkrec-ecapa-voxceleb) via the [MLX export](https://huggingface.co/aufklarer/SpeechBrain-ECAPA-VoxCeleb-20M-MLX). Flux checks the model file against its SHA-256 digest.

External tools and model weights retain their own terms. This source repository does not bundle model weights.

## Artwork and fonts

The [Flux icon](../Flux/Resources/AppIcon-LICENSE.txt) is available under CC0. The bundled fonts include their original notices for [Orbitron](../Flux/Resources/Fonts/OFL-Orbitron.txt), [Share Tech Mono](../Flux/Resources/Fonts/OFL-ShareTechMono.txt) and [DSEG](../Flux/Resources/Fonts/OFL-DSEG.txt).
