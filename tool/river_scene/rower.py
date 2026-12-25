def scull_arm(oval, limb, tag, s, shoulder):
    hz, ez = (.598, .525) if s == -1 else (.650, .545)
    elbow = (s*.288, -.473, ez)
    hand = (s*.084, -.23, hz)
    wrist = tuple(e + (h - e)*.77 for e, h in zip(elbow, hand))
    limb("UpperArm_" + tag, shoulder, elbow, .051, .038)
    oval("Elbow_" + tag, elbow, (.038, .038, .038))
    limb("Forearm_" + tag, elbow, wrist, .041, .025)
    limb("Palm_" + tag, wrist, hand, .025, .029)
    for i in range(4):
        x = s*(.054 + i*.020)
        limb("Finger%d_%s" % (i + 1, tag), (x, -.226, hz + .022), (x, -.200, hz - .012), .011, .009)
    limb("Thumb_" + tag, (s*.092, -.240, hz - .010), (s*.050, -.222, hz - .018), .013, .010)


def build_rower(oval, limb, arm=scull_arm):
    # 体幹は骨盤から肩へ約15度後傾
    oval("Pelvis", (0, -.36, .283), (.158, .112, .098))
    limb("Abdomen", (0, -.37, .32), (0, -.435, .56), .112, .118)
    oval("Ribcage", (0, -.462, .665), (.160, .108, .165))
    limb("Neck", (0, -.503, .81), (0, -.488, .97), .060, .051)
    oval("Cranium", (0, -.485, 1.055), (.076, .095, .105))
    oval("Jaw", (0, -.458, .997), (.055, .068, .060))
    oval("Nose", (0, -.391, 1.028), (.011, .017, .022))
    for tag, s in (("L", -1), ("R", 1)):
        # 胴の筋肉と肩帯
        oval("Glute_" + tag, (s*.074, -.385, .278), (.088, .100, .090))
        limb("Lat_" + tag, (s*.060, -.405, .43), (s*.098, -.487, .715), .070, .084)
        oval("Pectoral_" + tag, (s*.070, -.395, .715), (.078, .042, .058))
        limb("Trapezius_" + tag, (s*.025, -.503, .865), (s*.180, -.497, .797), .046, .050)
        oval("Ear_" + tag, (s*.075, -.487, 1.040), (.011, .021, .029))
        # 肘は外側かつ後方
        shoulder = (s*.192, -.495, .785)
        oval("Deltoid_" + tag, shoulder, (.062, .062, .068))
        arm(oval, limb, tag, s, shoulder)
        # 膝はわずかに上へ屈曲
        hip, knee, ankle = (s*.085, -.335, .287), (s*.098, .085, .322), (s*.092, .49, .164)
        limb("Thigh_" + tag, hip, knee, .086, .053)
        oval("Knee_" + tag, knee, (.051, .055, .052))
        limb("Shank_" + tag, knee, ankle, .049, .032)
        limb("Calf_" + tag, (s*.098, .150, .280), (s*.095, .320, .216), .048, .038)
        oval("Ankle_" + tag, ankle, (.035, .036, .036))
        limb("Heel_" + tag, ankle, (s*.092, .497, .128), .033, .031)
        limb("Foot_" + tag, (s*.092, .500, .135), (s*.100, .610, .258), .034, .025)
