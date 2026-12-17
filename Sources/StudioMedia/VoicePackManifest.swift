import Foundation

extension VoicePack {
    // This manifest is authenticated by the app's code signature, not by untrusted downloaded metadata.
    public static let offer: Offer = {
        let revision = "b5daee790bf7f94da74232259b4d8388dd2b80a7"
        let codecRevision = "ceff0d0749bfb3fa2d61149794ec6feef0d1e1ae"
        let model = "https://huggingface.co/pnnbao-ump/VieNeu-TTS-v3-Turbo/resolve/\(revision)/"
        let codec = "https://huggingface.co/OpenMOSS-Team/MOSS-Audio-Tokenizer-Nano-ONNX/resolve/\(codecRevision)/"
        func pin(_ base: String, _ remote: String, _ local: String, _ bytes: Int, _ hash: String) -> FilePin {
            FilePin(path: local, source: URL(string: base + remote)!, bytes: bytes, sha256: hash)
        }
        return Offer(revision: revision, presets: ["Adam", "Xuân Vĩnh"], files: [
            pin(model, "LICENSE", "LICENSE", 11_357, "c71d239df91726fc519c6eb72d318ec65820627232b2f796219e87dcf35d0ab4"),
            pin(model, "NOTICE", "NOTICE", 171, "4c0d69be0767f7b813293d99c429798086fee427eb9bc90cba70bbb65d1e02d3"),
            pin(model, "onnx_update/config.json", "onnx_update/config.json", 2_152, "17d89d414ee302a82db7b330bf57b4cdf8541569392119c81f552178cafcb79b"),
            pin(model, "onnx_update/tokenizer.json", "onnx_update/tokenizer.json", 22_320, "6cc6bcbe380b8c37bd9f2514e37c5dfa3e00e122c6e3125dae5c4afe48e39158"),
            pin(model, "onnx_update/vieneu_acoustic_cached.onnx", "onnx_update/vieneu_acoustic_cached.onnx", 7_207_223, "f631e3387c788c3d8b9a5ac5df94952af5bc4c4d1049ff8a751e76a246fff2d4"),
            pin(model, "onnx_update/vieneu_backbone_shared.data", "onnx_update/vieneu_backbone_shared.data", 415_319_040, "c7c072193db33d0542457e2612c7272c44c4279d1cafaf0aa4c379964911db2f"),
            pin(model, "onnx_update/vieneu_decode_step.onnx", "onnx_update/vieneu_decode_step.onnx", 306_134, "bedc379cea61ea5d616312750d95ad3924e055856662d19187a889a5edc24ceb"),
            pin(model, "onnx_update/vieneu_prefill.onnx", "onnx_update/vieneu_prefill.onnx", 324_499, "27f8b064f6b57b5448e95d095f1959588c005d614678045c2b97ecccf3b7a0f7"),
            pin(model, "onnx_update/vieneu_v3_heads.npz", "onnx_update/vieneu_v3_heads.npz", 52_219_622, "fb22484baa424bbb775133a6e5f0d00d6299b2b256fbe3312a864b85b9aed01e"),
            pin(codec, "README.md", "codec/MODEL-CARD.md", 4_892, "3c7b9e9ef1c8c5e5c829a077a1d32c1f7aea1668f2bf17ead318ff04bf1e6fe4"),
            pin(codec, "moss_audio_tokenizer_decode_full.onnx", "codec/moss_audio_tokenizer_decode_full.onnx", 681_902, "0fbbafe3fd4afa2a019af5c5ced204af6e2d1db044fa40f021525d2aee95b4ac"),
            pin(codec, "moss_audio_tokenizer_decode_shared.data", "codec/moss_audio_tokenizer_decode_shared.data", 44_198_912, "e69d52e0f4e84ca27850557ee54face46632d3a5a16c89bd246c7c408466dcad")
        ])
    }()
}
