# calib.py <model> <out-dir>
# Computes per-tensor FP8 scales for the KV cache with llm-compressor and saves a copy of the
# model with those scales. Weights stay BF16, so only the KV cache changes.
# Recipe from the vLLM docs (features/quantization/quantized_kvcache.md), without the query part.
import sys
from datasets import load_dataset
from transformers import AutoModelForCausalLM, AutoTokenizer
from llmcompressor import oneshot
from llmcompressor.modifiers.quantization import QuantizationModifier
from compressed_tensors.quantization import QuantizationArgs

model_id, out = sys.argv[1:3]
SAMPLES, SEQ = 512, 2048

model = AutoModelForCausalLM.from_pretrained(model_id, dtype="auto")
tok = AutoTokenizer.from_pretrained(model_id)
ds = load_dataset("HuggingFaceH4/ultrachat_200k", split=f"train_sft[:{SAMPLES}]").shuffle(seed=42)
ds = ds.map(lambda ex: tok(tok.apply_chat_template(ex["messages"], tokenize=False),
                           padding=False, max_length=SEQ, truncation=True, add_special_tokens=False),
            remove_columns=ds.column_names)

recipe = QuantizationModifier(kv_cache_scheme=QuantizationArgs(num_bits=8, type="float", strategy="tensor"))
oneshot(model=model, dataset=ds, recipe=recipe, max_seq_length=SEQ, num_calibration_samples=SAMPLES)

model.save_pretrained(out, save_compressed=True)
tok.save_pretrained(out)
print("saved", out)
