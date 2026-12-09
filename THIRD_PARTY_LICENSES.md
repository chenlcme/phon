# Third-Party Licenses & Notices

Phon builds exclusively on native Apple macOS frameworks (`AppKit`, `SwiftUI`, `WebKit`, `CoreAudio`, `Accelerate`, `Network`, `Security`) and has no external Swift package dependencies.

Built-in acoustic calibration profiles include data derived from the following open-source project:

---

## AutoEq

- **Project**: [jaakkopasanen/AutoEq](https://github.com/jaakkopasanen/AutoEq)
- **Usage**: Built-in Parametric EQ calibration curves bundled in `Sources/Phon/Resources/Audio/headphone_profiles.json`
- **License**: MIT License (Copyright (c) 2018-2022 Jaakko Pasanen)
- **Full license text**: Included in the repository and application bundle at [`Sources/Phon/Resources/Audio/AutoEq-LICENSE.txt`](Sources/Phon/Resources/Audio/AutoEq-LICENSE.txt)
