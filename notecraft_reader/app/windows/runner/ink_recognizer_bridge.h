#ifndef RUNNER_INK_RECOGNIZER_BRIDGE_H_
#define RUNNER_INK_RECOGNIZER_BRIDGE_H_

#include <flutter/binary_messenger.h>

#include <memory>
#include <string>

// Exposes the Windows built-in handwriting recognizer (InkRecognizer) to Dart.
//
// The channel is "notecraft/inkocr". Recognition runs on a worker thread
// because InkRecognizerContainer::RecognizeAsync blocks; the result is posted
// back to the platform thread through a message-only window so the method
// channel reply is always completed on the thread that owns it.
class InkRecognizerBridge {
 public:
  InkRecognizerBridge();
  ~InkRecognizerBridge();

  bool Start(flutter::BinaryMessenger* messenger);
  void Stop();

  const std::string& status() const;

  struct Impl;

 private:
  std::unique_ptr<Impl> impl_;
};

#endif  // RUNNER_INK_RECOGNIZER_BRIDGE_H_
