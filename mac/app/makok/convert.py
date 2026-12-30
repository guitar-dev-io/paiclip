"""แปลงโมเดล MaKokTTS-v1 เป็นรุ่นที่เบาหรือเร็วกว่า (รันด้วย Python ของ makok/env)

  python convert.py mlx  bf16|int8|int4  <checkpoint PyTorch>  <ปลายทาง>
  python convert.py onnx int8|int4       <โฟลเดอร์ ONNX FP32>  <ปลายทาง>

MLX: ตัวพูด (talker + code predictor) ถูกแปลงหรือบีบ ส่วน speaker encoder, speech tokenizer (ทั้ง encoder และ decoder)
และ embedding ของข้อความกับแท็กอารมณ์คงความละเอียดเดิม จึงไม่เสียความสามารถโคลนเสียงและแท็กอารมณ์
"""
import os, shutil, sys
from pathlib import Path

os.environ.update(HF_HUB_OFFLINE="1", TRANSFORMERS_OFFLINE="1")


def to_mlx(quant, src, dst):
    from mlx_audio.convert import convert
    q = {"int8": 8, "int4": 4}.get(quant)
    convert(str(src), str(dst), dtype="bfloat16", quantize=bool(q), q_bits=q, q_group_size=64 if q else None, model_domain="tts")


def to_onnx(quant, src, dst):
    """บีบเฉพาะน้ำหนัก (MatMulNBits) ไม่ใช้ quantize_dynamic แบบสคริปต์ต้นฉบับ เพราะวัดแล้วคำเพี้ยนมาก (ตัวเลขอยู่ใน MAKOKTTS.md)"""
    import onnx
    from onnxruntime.quantization.matmul_nbits_quantizer import DefaultWeightOnlyQuantConfig, MatMulNBitsQuantizer
    dst.mkdir(parents=True, exist_ok=True)
    # code predictor คง 8 บิตเสมอ และใช้แบบ asymmetric ซึ่งวัดแล้วเพี้ยนน้อยกว่า
    big = {"talker.onnx": {"int8": 8, "int4": 4}[quant], "code_predictor.onnx": 8}
    for f in sorted(src.iterdir()):
        if f.name in big:
            how = DefaultWeightOnlyQuantConfig(block_size=32, is_symmetric=False, accuracy_level=4, bits=big[f.name])
            z = MatMulNBitsQuantizer(onnx.load(str(f)), algo_config=how)
            z.process()
            onnx.save(z.model.model, str(dst / f.name))
        elif f.is_file():
            shutil.copy2(f, dst / f.name)


if __name__ == "__main__":
    kind, quant, src, dst = sys.argv[1:5]
    {"mlx": to_mlx, "onnx": to_onnx}[kind](quant, Path(src), Path(dst))
