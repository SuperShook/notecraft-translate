// Copyright (c) MASIC AI
// All rights reserved.
//
// This source code is licensed under the license found in the
// LICENSE file in the root directory of this source tree.

#ifndef FLUTTER_ONNXRUNTIME_TENSOR_MANAGER_H_
#define FLUTTER_ONNXRUNTIME_TENSOR_MANAGER_H_

#include "pch.h"
#include "session_manager.h"

namespace flutter_onnxruntime {

// Holds a cloned Ort::Value together with its backing data buffer.
// When this struct goes out of scope, both the tensor and its memory are freed.
// Field order matters: buffer is declared first so that value (declared second)
// is destroyed first, ensuring the Ort::Value is released before its backing memory.
struct ClonedTensor {
  std::vector<uint8_t> buffer;
  Ort::Value value{nullptr};
};

// Manages OrtValue objects (tensors) with safe memory management
class TensorManager {
public:
  TensorManager();
  ~TensorManager();

  // Disallow copy and assign
  TensorManager(const TensorManager &) = delete;
  TensorManager &operator=(const TensorManager &) = delete;

  // Create a tensor from Float32List data
  std::string createFloat32Tensor(const std::vector<float> &data, const std::vector<int64_t> &shape);

  // Create a tensor from Int32List data
  std::string createInt32Tensor(const std::vector<int32_t> &data, const std::vector<int64_t> &shape);

  // Create a tensor from Int64List data
  std::string createInt64Tensor(const std::vector<int64_t> &data, const std::vector<int64_t> &shape);

  // Create a tensor from Uint8List data
  std::string createUint8Tensor(const std::vector<uint8_t> &data, const std::vector<int64_t> &shape);

  // Create a tensor from Boolean data
  std::string createBoolTensor(const std::vector<bool> &data, const std::vector<int64_t> &shape);

  // Create a tensor from String data
  std::string createStringTensor(const std::vector<std::string> &data, const std::vector<int64_t> &shape);

  // Convert between tensor formats
  std::string convertTensor(const std::string &tensor_id, const std::string &target_type);

  // Convert float32 tensor to another type
  std::string convertFloat32To(const std::string &tensor_id, const std::string &target_type);

  // Convert int32 tensor to another type
  std::string convertInt32To(const std::string &tensor_id, const std::string &target_type);

  // Convert int64 tensor to another type
  std::string convertInt64To(const std::string &tensor_id, const std::string &target_type);

  // Convert uint8 tensor to another type
  std::string convertUint8To(const std::string &tensor_id, const std::string &target_type);

  // Convert bool tensor to another type
  std::string convertBoolTo(const std::string &tensor_id, const std::string &target_type);

  // Store a tensor with a specific ID (used for output tensors)
  void storeTensor(const std::string &tensor_id, Ort::Value &&tensor);

  // Get data from a tensor
  flutter::EncodableValue getTensorData(const std::string &tensor_id);

  /// 对 [n, t, c] 的 float32 张量沿**最后一维**求 argmax，并把「空格类」的概率
  /// 一并取出。返回 {shape:[n,t], bestIdx:Int32List, bestVal:Float32List,
  /// spaceVal:Float32List}。
  ///
  /// 为什么要这个：rec 的类别数 = 字典长度 + 1（本项目的字典 18,708 行，
  /// 即 18,710 类），一次 6x180x18710 的输出是 77 MB。为了拿 6x180 个答案
  /// 搬 77 MB 到 Dart 是完全不必要的开销（实测一页 7 次调用共 530 MB、1.2 s）。
  ///
  /// [space_index] 为负表示「不取空格概率」。
  flutter::EncodableValue getTensorReduced(const std::string &tensor_id,
                                           int space_index);

  /// 按元素下标批量取值（evidence 用：只要几十个值，不必搬整个张量）。
  flutter::EncodableValue getTensorGather(const std::string &tensor_id,
                                         const std::vector<int32_t> &indices);

  // Release a tensor
  bool releaseTensor(const std::string &tensor_id);

  // Get the OrtValue for a tensor ID
  Ort::Value *getTensor(const std::string &tensor_id);

  // Get the type of a tensor
  std::string getTensorType(const std::string &tensor_id);

  // Get the shape of a tensor
  std::vector<int64_t> getTensorShape(const std::string &tensor_id);

  // Generate a unique tensor ID
  std::string generateTensorId();

  // Clone a tensor, returning both the Ort::Value and its backing buffer
  ClonedTensor cloneTensor(const std::string &tensor_id);

private:
  ClonedTensor cloneTensorLocked(const std::string &tensor_id);

  // Map of tensor IDs to OrtValue objects
  std::unordered_map<std::string, std::unique_ptr<Ort::Value>> tensors_;

  // Map of tensor IDs to their data types
  std::unordered_map<std::string, std::string> tensor_types_;

  // Map of tensor IDs to their shapes
  std::unordered_map<std::string, std::vector<int64_t>> tensor_shapes_;

  // Memory for tensor data that needs to persist
  std::unordered_map<std::string, std::vector<uint8_t>> tensor_data_buffers_;

  // Mutex for thread safety
  std::mutex mutex_;

  // Memory info for CPU memory
  Ort::MemoryInfo memory_info_{nullptr};
};

} // namespace flutter_onnxruntime

#endif // FLUTTER_ONNXRUNTIME_TENSOR_MANAGER_H_