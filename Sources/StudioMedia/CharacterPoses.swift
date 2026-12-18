extension CharacterRig {
    // T058: original link angles for the approved host-v1 pose names. Limbs stay inside the 240 x 320 box
    // at every proportion bound and for both bottoms.
    static let poses: [String: Pose] = [
        "carry": Pose(leftArm: .init(upper: -16, lower: 45), rightArm: .init(upper: 16, lower: -45),
                      leftLeg: .init(upper: -6, lower: -2), rightLeg: .init(upper: 7, lower: 2),
                      leftArmInFront: true, rightArmInFront: true),
        "idle": idle,
        "point": Pose(leftArm: .init(upper: -32, lower: 52), rightArm: .init(upper: 84, lower: 88),
                      leftLeg: .init(upper: -8, lower: -3), rightLeg: .init(upper: 10, lower: 2),
                      leftArmInFront: true),
        "sit": Pose(leftArm: .init(upper: -40, lower: 18), rightArm: .init(upper: 40, lower: -18),
                    leftLeg: .init(upper: -72, lower: -8), rightLeg: .init(upper: 72, lower: 8)),
        "think": Pose(leftArm: .init(upper: 56, lower: 166), rightArm: .init(upper: 20, lower: 12),
                      leftLeg: .init(upper: -6, lower: -2), rightLeg: .init(upper: 8, lower: 2),
                      leftArmInFront: true),
        "walk": Pose(leftArm: .init(upper: 28, lower: 38), rightArm: .init(upper: -30, lower: -18),
                     leftLeg: .init(upper: -22, lower: -8), rightLeg: .init(upper: 26, lower: 8)),
    ]

    static func pose(named name: String) -> Pose? {
        poses[name]
    }
}
