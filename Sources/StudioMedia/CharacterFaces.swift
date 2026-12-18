extension CharacterRig {
    // T059: original face marks in default head coordinates, shared through the chin-pinned facePart transform.
    func face(named name: String) -> [Part]? {
        switch name {
        case "focused": focusedFace()
        case "happy": happyFace()
        case "neutral": neutralFace()
        case "sad": sadFace()
        case "surprised": surprisedFace()
        default: nil
        }
    }

    private var faceGlint: String { faceInk == "#2C2637" ? "#FFF1D8" : "#2C2637" }

    private func focusedFace() -> [Part] {
        [
            facePart("face.brows", faceInk, stroke(2.4) { p in
                p.move(90, 77); p.line(105, 82); p.move(135, 82); p.line(150, 77)
            }),
            facePart("face.eye.left", faceInk, oval(94, 88, 8, 8)),
            facePart("face.eye.right", faceInk, oval(136, 88, 8, 8)),
            facePart("face.eye-glint.left", faceGlint, oval(96, 90, 2.2, 2.2)),
            facePart("face.eye-glint.right", faceGlint, oval(138, 90, 2.2, 2.2)),
            facePart("face.nose", faceInk, stroke(1.8) { p in
                p.move(119, 95); p.quad(115, 101, 121, 101)
            }),
            facePart("face.mouth", faceInk, stroke(2.4) { p in p.move(110, 113); p.line(130, 113) }),
        ]
    }

    private func happyFace() -> [Part] {
        [
            facePart("face.brows", faceInk, stroke(2.2) { p in
                p.move(91, 78); p.quad(98, 72, 105, 75); p.move(135, 75); p.quad(142, 72, 149, 78)
            }),
            facePart("face.eye.left", faceInk, stroke(2.6) { p in
                p.move(93, 92); p.quad(98, 84, 103, 92)
            }),
            facePart("face.eye.right", faceInk, stroke(2.6) { p in
                p.move(135, 92); p.quad(140, 84, 145, 92)
            }),
            facePart("face.nose", faceInk, stroke(1.8) { p in
                p.move(119, 95); p.quad(115, 101, 121, 101)
            }),
            facePart("face.mouth", faceInk, shape { p in
                p.move(108, 107); p.quad(120, 111, 132, 107)
                p.quad(120, 126, 108, 107); p.closeSubpath()
            }),
        ]
    }

    private func sadFace() -> [Part] {
        [
            facePart("face.brows", faceInk, stroke(2.2) { p in
                p.move(90, 82); p.quad(98, 78, 105, 74); p.move(135, 74); p.quad(142, 78, 150, 82)
            }),
            facePart("face.eye.left", faceInk, oval(95, 88, 7, 10)),
            facePart("face.eye.right", faceInk, oval(137, 88, 7, 10)),
            facePart("face.eye-glint.left", faceGlint, oval(97, 93, 2.2, 2.4)),
            facePart("face.eye-glint.right", faceGlint, oval(139, 93, 2.2, 2.4)),
            facePart("face.nose", faceInk, stroke(1.8) { p in
                p.move(119, 95); p.quad(115, 101, 121, 101)
            }),
            facePart("face.mouth", faceInk, stroke(2.4) { p in
                p.move(109, 117); p.quad(120, 108, 131, 117)
            }),
        ]
    }

    private func surprisedFace() -> [Part] {
        [
            facePart("face.brows", faceInk, stroke(2.2) { p in
                p.move(91, 72); p.quad(98, 66, 106, 70); p.move(134, 70); p.quad(142, 66, 149, 72)
            }),
            facePart("face.eye.left", faceInk, oval(92, 83, 12, 16)),
            facePart("face.eye.right", faceInk, oval(134, 83, 12, 16)),
            facePart("face.eye-glint.left", faceGlint, oval(95, 86, 3.2, 4)),
            facePart("face.eye-glint.right", faceGlint, oval(137, 86, 3.2, 4)),
            facePart("face.nose", faceInk, stroke(1.8) { p in
                p.move(119, 97); p.quad(115, 103, 121, 103)
            }),
            facePart("face.mouth", faceInk, oval(112, 106, 16, 16)),
        ]
    }
}
