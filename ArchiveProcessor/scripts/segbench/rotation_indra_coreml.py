#!/usr/bin/env python3
"""Convert the pinned Apache-2.0 Indra Tiny orientation graph to Core ML.

Use onnx==1.23.2, onnxruntime==1.32.0 and coremltools==9.0 on macOS.
Run under the heavy lock with the upstream orient.onnx and a new output path.
"""
import argparse
from hashlib import sha256
from pathlib import Path

import coremltools as ct
from coremltools.converters.mil import Builder as mb
import numpy as np
import onnx
from onnx import helper, numpy_helper
import onnxruntime as ort

SOURCE = "https://huggingface.co/datalab-to/indra-tiny/tree/3ad0f39b22b21028792139f257a80986b51ea51b"
SHA256 = "1d3b50d64ac37774475db48511ae2c0e8819e0728df3af43bde4dd5138773592"
SHAPE = (1, 1, 768, 768)


def dequantize(weight, scale, axis, block_size=0):
    if block_size:
        scale = np.repeat(scale, block_size, axis=axis)
        return weight.astype(np.float32) * np.take(scale, np.arange(weight.shape[axis]), axis=axis)
    shape = [1] * weight.ndim
    shape[axis] = weight.shape[axis]
    return weight.astype(np.float32) * scale.reshape(shape)


def convert(graph):
    @mb.program(input_specs=[mb.TensorSpec(shape=SHAPE)], opset_version=ct.target.macOS14)
    def program(x):
        values = {tensor.name: numpy_helper.to_array(tensor) for tensor in graph.initializer}
        values["x"] = x
        for node in graph.node:
            args = [values[name] for name in node.input]
            attrs = {a.name: helper.get_attribute_value(a) for a in node.attribute}
            op = node.op_type
            if op == "Cast":
                result = args[0].astype(helper.tensor_dtype_to_np_dtype(attrs["to"]))
            elif op == "DequantizeLinear":
                result = dequantize(*args, **attrs)
            elif op == "Conv":
                result = mb.conv(x=args[0], weight=args[1], bias=args[2], pad_type="custom",
                                 pad=np.array(attrs["pads"]).reshape(2, 2).T.flatten(),
                                 strides=attrs["strides"], dilations=attrs["dilations"], groups=attrs["group"])
            elif op == "HardSwish":
                result = mb.mul(x=args[0], y=mb.sigmoid_hard(x=args[0], alpha=1 / 6, beta=0.5))
            elif op == "Add":
                result = mb.add(x=args[0], y=args[1])
            elif op == "Constant":
                result = numpy_helper.to_array(attrs["value"])
            elif op == "ReduceMean":
                result = mb.reduce_mean(x=args[0], axes=args[1], keep_dims=bool(attrs["keepdims"]))
            elif op == "Gemm" and attrs == {"alpha": 1.0, "beta": 1.0, "transB": 1}:
                result = mb.linear(x=args[0], weight=args[1], bias=args[2])
            elif op == "Softmax":
                result = mb.softmax(x=args[0], axis=attrs["axis"], name="probabilities")
            else:
                raise ValueError(f"unexpected operator {op}")
            values[node.output[0]] = result
        return values["p"]

    return ct.convert(program, convert_to="mlprogram", minimum_deployment_target=ct.target.macOS14,
                      compute_precision=ct.precision.FLOAT32, compute_units=ct.ComputeUnit.CPU_ONLY,
                      skip_model_load=False)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("onnx", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    raw = args.onnx.read_bytes()
    if sha256(raw).hexdigest() != SHA256:
        raise ValueError("orient.onnx does not match the pinned upstream graph")
    model = convert(onnx.load_from_string(raw).graph)
    model.author = "Datalab"
    model.license = "Apache-2.0"
    model.short_description = "Indra Tiny orientation, converted from ONNX to Core ML."
    model.user_defined_metadata["source"] = SOURCE
    model.user_defined_metadata["onnx_sha256"] = SHA256

    options = ort.SessionOptions()
    options.intra_op_num_threads = 1
    session = ort.InferenceSession(raw, options, providers=["CPUExecutionProvider"])
    rng = np.random.default_rng(50)
    inputs = [np.zeros(SHAPE, dtype=np.float32), rng.random(SHAPE, dtype=np.float32)]
    page = np.zeros(SHAPE[-2:], dtype=np.float32)
    for row in range(70, 700, 18):
        page[row:row + 4, 60:int(rng.integers(280, 550))] = 0.8
    inputs.extend(np.rot90(page, k).copy().reshape(SHAPE) for k in range(4))
    errors = []
    for ink in inputs:
        expected, = session.run(None, {"x": ink})
        actual = model.predict({"x": ink})["probabilities"]
        np.testing.assert_allclose(actual, expected, atol=1e-4, rtol=0)
        errors.append(float(np.max(np.abs(actual - expected))))
    model.save(str(args.output))
    print(f"ONNX/Core ML parity on {len(inputs)} tensors: max probability difference {max(errors):.6g}")


if __name__ == "__main__":
    main()
