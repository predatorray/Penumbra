# Third-party material

If you ship the app, include these notices with it. All models run on the device.

## Photos on the look cards

`Penumbra/Resources/Looks`, crops of photos from Unsplash, made smaller. They are under the Unsplash License
(https://unsplash.com/license), not the app's: free to use and change, also commercially, but not to be sold
without significant changes or gathered into a service like Unsplash. Credit is not required, but deserved:

| File | Look | Photographer | Photo |
|---|---|---|---|
| `look-daylight.jpg` | Daylight | Drew Geraets | https://unsplash.com/photos/NtrxaEdbMXU |
| `look-portra.jpg` | Warm Negative | Matthew Wiebe | https://unsplash.com/photos/2Ts5HnA67k8 |
| `look-teal-amber.jpg` | Teal & Amber | Charles Forerunner | https://unsplash.com/photos/gapYVvUg1M8 |
| `look-noir.jpg` | Noir | Afroz Nawaf | https://unsplash.com/photos/dSyWD7oRns8 |
| `look-dusk.jpg` | Dusk | Dirk Sebregts | https://unsplash.com/photos/jGKBncKGbrc |
| `look-forest.jpg` | Forest | Antoine Beauvillain | https://unsplash.com/photos/0Kw44ElHN3A |
| `look-faded.jpg` | Faded | Dietmar Becker | https://unsplash.com/photos/8Zt0xOOK4nI |
| `look-punch.jpg` | Punch | Martin Wessely | https://unsplash.com/photos/GDvSktiPIQQ |

## MI-GAN (Smart Erase)

`Penumbra/Models/MIGAN512.mlpackage`, converted from the 512-pixel Places2 model by
`Tools/models/convert_migan.py`. Source: https://github.com/Picsart-AI-Research/MI-GAN. The code and the
weights have the same licence:

```
MIT License

Copyright (c) 2024 Picsart AI Research (PAIR)

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## Downloaded by Scripts/fetch-models.sh

These are not in the repository. Apple published the Core ML conversions under the Apache License 2.0
(https://www.apache.org/licenses/LICENSE-2.0).

- SAM 2.1 Tiny, object selection: https://huggingface.co/apple/coreml-sam2.1-tiny
- DETR ResNet-50, sky and landscape selection: https://huggingface.co/apple/coreml-detr-semantic-segmentation
- Depth Anything V2 Small, depth range and lens blur: https://huggingface.co/apple/coreml-depth-anything-v2-small
