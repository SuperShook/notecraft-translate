#include "ink_recognizer_bridge.h"

#include <windows.h>

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

// C++/WinRT ships with the Windows SDK. Its headers are not written for /W4
// /WX, so silence them for the duration of the includes only.
#pragma warning(push, 0)
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Foundation.Numerics.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.UI.Input.Inking.Analysis.h>
#include <winrt/Windows.UI.Input.Inking.h>
#pragma warning(pop)

#include <algorithm>
#include <atomic>
#include <cstring>
#include <condition_variable>
#include <cstdio>
#include <deque>
#include <map>
#include <mutex>
#include <string>
#include <thread>
#include <utility>
#include <vector>

namespace {

constexpr char kChannelName[] = "notecraft/inkocr";
constexpr UINT kDoneMessage = WM_APP + 0x4F1;
constexpr wchar_t kNotifyClass[] = L"NotecraftInkOcrNotify";

// UTF-8 bytes of the Chinese word for "Chinese", used to spot the
// "Microsoft <Chinese> Handwriting Recognizer" entry without depending on the
// source file encoding.
constexpr char kChineseUtf8[] = "\xe4\xb8\xad\xe6\x96\x87";

std::string Utf8(const winrt::hstring& text) {
  if (text.empty()) {
    return std::string();
  }
  const int size = WideCharToMultiByte(CP_UTF8, 0, text.c_str(), -1, nullptr, 0,
                                       nullptr, nullptr);
  if (size <= 1) {
    return std::string();
  }
  std::string out(static_cast<size_t>(size), '\0');
  WideCharToMultiByte(CP_UTF8, 0, text.c_str(), -1, out.data(), size, nullptr,
                      nullptr);
  out.pop_back();
  return out;
}

struct PointF {
  float x = 0.0f;
  float y = 0.0f;
};

struct StrokeData {
  std::vector<PointF> points;
  std::vector<float> pressures;
};

struct Request {
  int id = 0;
  bool list_only = false;
  std::string language;
  std::vector<StrokeData> strokes;
};

// InkPoint pressure is a normalized 0..1 float. Flutter hands us the raw
// Windows value on a 0..1024 scale (see flutter_windows_view.cc: pressure_max =
// kMaxPenPressure = 1024), so anything above 1 is a raw value and must be
// divided down. Without this every point collapsed to pressure 1.0 and the
// recognizer saw a uniform-thickness line.
// Number of characters (code points) in a UTF-8 string.
int CountChars(const std::string& text) {
  int count = 0;
  for (size_t i = 0; i < text.size();) {
    const unsigned char c = static_cast<unsigned char>(text[i]);
    if (c < 0x80) {
      count++;
      i++;
    } else if (c >= 0xE0) {
      count++;
      i += 3;
    } else if (c >= 0xC0) {
      count++;
      i += 2;
    } else {
      i++;
    }
  }
  return count;
}

// Number of CJK characters in a UTF-8 string.
int CountCjk(const std::string& text) {
  int count = 0;
  for (size_t i = 0; i < text.size();) {
    const unsigned char c = static_cast<unsigned char>(text[i]);
    if (c >= 0xE0) {
      count++;
      i += 3;
    } else if (c >= 0xC0) {
      i += 2;
    } else {
      i++;
    }
  }
  return count;
}

float ClampPressure(float value) {
  if (!(value > 0.0f)) {
    return 0.5f;
  }
  if (value > 1.0f) {
    return value > 1024.0f ? 1.0f : value / 1024.0f;
  }
  return value;
}

flutter::EncodableValue Failure(const std::string& message) {
  flutter::EncodableMap out;
  out[flutter::EncodableValue("ok")] = flutter::EncodableValue(false);
  out[flutter::EncodableValue("error")] = flutter::EncodableValue(message);
  return flutter::EncodableValue(out);
}

flutter::EncodableValue DescribeRecognizers() {
  using winrt::Windows::UI::Input::Inking::InkRecognizer;
  using winrt::Windows::UI::Input::Inking::InkRecognizerContainer;
  flutter::EncodableList names;
  try {
    InkRecognizerContainer container;
    auto recognizers = container.GetRecognizers();
    for (uint32_t i = 0; i < recognizers.Size(); ++i) {
      InkRecognizer entry = recognizers.GetAt(i);
      names.push_back(flutter::EncodableValue(Utf8(entry.Name())));
    }
  } catch (const winrt::hresult_error& error) {
    return Failure("GetRecognizers failed: " + Utf8(error.message()));
  } catch (...) {
    return Failure("GetRecognizers failed");
  }
  flutter::EncodableMap out;
  out[flutter::EncodableValue("ok")] = flutter::EncodableValue(true);
  out[flutter::EncodableValue("recognizers")] = flutter::EncodableValue(names);
  return flutter::EncodableValue(out);
}

// One recognized block: text plus the box it covers. The English recognizer
// splits a line into several of these; the Chinese one usually returns one.
struct Segment {
  winrt::Windows::Foundation::Rect box;
  std::string text;
};

// Recognize one group of strokes with one recognizer, return the top candidate.
std::string RecognizeGroup(
    winrt::Windows::UI::Input::Inking::InkRecognizerContainer const& container,
    winrt::Windows::UI::Input::Inking::InkRecognizer const& recognizer,
    const std::vector<StrokeData>& strokes,
    flutter::EncodableList* candidates,
    std::vector<Segment>* segments = nullptr) {
  using winrt::Windows::Foundation::Numerics::float3x2;
  using winrt::Windows::UI::Input::Inking::InkDrawingAttributes;
  using winrt::Windows::UI::Input::Inking::InkPoint;
  using winrt::Windows::UI::Input::Inking::InkRecognitionTarget;
  using winrt::Windows::UI::Input::Inking::InkStrokeBuilder;
  using winrt::Windows::UI::Input::Inking::InkStrokeContainer;

  InkStrokeBuilder builder;
  InkDrawingAttributes attributes;
  attributes.Size({4.0f, 4.0f});
  attributes.Color({0, 0, 0, 255});
  builder.SetDefaultDrawingAttributes(attributes);

  InkStrokeContainer collection;
  for (const StrokeData& stroke : strokes) {
    if (stroke.points.empty()) {
      continue;
    }
    std::vector<InkPoint> ink_points;
    ink_points.reserve(stroke.points.size());
    for (size_t i = 0; i < stroke.points.size(); ++i) {
      const float pressure =
          i < stroke.pressures.size() ? ClampPressure(stroke.pressures[i])
                                      : 0.5f;
      ink_points.push_back(
          InkPoint({stroke.points[i].x, stroke.points[i].y}, pressure));
    }
    collection.AddStroke(
        builder.CreateStrokeFromInkPoints(ink_points, float3x2::identity()));
  }
  if (collection.GetStrokes().Size() == 0) {
    return std::string();
  }
  container.SetDefaultRecognizer(recognizer);
  auto results =
      container.RecognizeAsync(collection, InkRecognitionTarget::All).get();
  if (results.Size() == 0) {
    return std::string();
  }
  if (segments != nullptr) {
    for (uint32_t i = 0; i < results.Size(); ++i) {
      auto seg_texts = results.GetAt(i).GetTextCandidates();
      if (seg_texts.Size() == 0) {
        continue;
      }
      Segment seg;
      seg.box = results.GetAt(i).BoundingRect();
      seg.text = Utf8(seg_texts.GetAt(0));
      segments->push_back(seg);
    }
  }
  auto texts = results.GetAt(0).GetTextCandidates();
  if (texts.Size() == 0) {
    return std::string();
  }
  if (candidates != nullptr) {
    for (uint32_t i = 0; i < texts.Size() && i < 5; ++i) {
      candidates->push_back(flutter::EncodableValue(Utf8(texts.GetAt(i))));
    }
  }
  return Utf8(texts.GetAt(0));
}

// Bounding box of one stroke, used to assign strokes to analyzer lines.
void StrokeBounds(const StrokeData& stroke, float* min_x, float* min_y,
                  float* max_x, float* max_y) {
  *min_x = 1e9f;
  *min_y = 1e9f;
  *max_x = -1e9f;
  *max_y = -1e9f;
  for (const PointF& p : stroke.points) {
    if (p.x < *min_x) *min_x = p.x;
    if (p.x > *max_x) *max_x = p.x;
    if (p.y < *min_y) *min_y = p.y;
    if (p.y > *max_y) *max_y = p.y;
  }
}

// GB2312 level of one CJK character, via codepage 936:
//   1 = 0xB0A1-0xD7F9 (3755 most common characters)
//   2 = 0xD8A1-0xF7FE (3008 less common characters)
//   0 = not in GB2312 at all (rare / variant / radical)
// The user asked to drop rare characters entirely: a note-taking app never
// needs them, and the recognizer offers them constantly as alternates.

// Number of characters (code points) in a UTF-8 string.

// Count of CJK characters that are NOT in GB2312 level 1. Used as a penalty:
// a candidate full of rare characters loses to one written in common ones.
// Strokes whose centre lies inside [box] (padded). Used to re-recognize one
// segment with the other recognizer.
std::vector<StrokeData> StrokesInBox(const std::vector<StrokeData>& strokes,
                                     const winrt::Windows::Foundation::Rect& box,
                                     float pad) {
  std::vector<StrokeData> out;
  for (const StrokeData& stroke : strokes) {
    if (stroke.points.empty()) {
      continue;
    }
    float min_x = 0, min_y = 0, max_x = 0, max_y = 0;
    StrokeBounds(stroke, &min_x, &min_y, &max_x, &max_y);
    const float cx = (min_x + max_x) * 0.5f;
    const float cy = (min_y + max_y) * 0.5f;
    if (cx >= box.X - pad && cx <= box.X + box.Width + pad &&
        cy >= box.Y - pad && cy <= box.Y + box.Height + pad) {
      out.push_back(stroke);
    }
  }
  return out;
}
flutter::EncodableValue Recognize(const Request& request) {
  using winrt::Windows::Foundation::Rect;
  using winrt::Windows::UI::Input::Inking::InkDrawingAttributes;
  using winrt::Windows::UI::Input::Inking::InkRecognitionTarget;
  using winrt::Windows::UI::Input::Inking::InkRecognizer;
  using winrt::Windows::UI::Input::Inking::InkRecognizerContainer;

  const ULONGLONG started = GetTickCount64();
  try {
    InkRecognizerContainer container;
    auto recognizers = container.GetRecognizers();
    if (recognizers.Size() == 0) {
      return Failure("no handwriting recognizer is installed");
    }

    // Pick one Chinese and one English recognizer. InkRecognizer has no
    // LanguageTag in C++/WinRT, so selection is by name substring.
    InkRecognizer chinese{nullptr};
    InkRecognizer english{nullptr};
    uint32_t chinese_index = 0;
    for (uint32_t i = 0; i < recognizers.Size(); ++i) {
      InkRecognizer candidate = recognizers.GetAt(i);
      const std::string name = Utf8(candidate.Name());
      const bool is_chinese = name.find(kChineseUtf8) != std::string::npos ||
                              name.find("Chinese") != std::string::npos;
      if (is_chinese && !chinese) {
        chinese = candidate;
        chinese_index = i;
      }
      if (!english && name.find("English (US)") != std::string::npos) {
        english = candidate;
      }
    }
    if (!chinese) {
      chinese = recognizers.GetAt(0);
      chinese_index = 0;
    }
    if (!english) {
      english = chinese;
    }

    // ---- Step 1: recognize the whole page with both recognizers ----
    // Why not InkAnalyzer line nodes: measured on real pen data, the
    // analyzer split one visual Chinese line into two ("情" | "人眼里出西施"),
    // so lines are grouped here by the segment boxes instead.
    flutter::EncodableList zh_candidates;
    std::vector<Segment> zh_segments;
    const std::string zh_text = RecognizeGroup(
        container, chinese, request.strokes, &zh_candidates, &zh_segments);
    flutter::EncodableList en_candidates;
    std::vector<Segment> en_segments;
    const std::string en_text = RecognizeGroup(
        container, english, request.strokes, &en_candidates, &en_segments);

    if (zh_segments.empty() && en_segments.empty()) {
      return Failure("no strokes to recognize");
    }

    // "auto" (or empty) = pick per segment; "zh"/"en" = force one engine.
    const bool force_zh = request.language == "zh";
    const bool force_en = request.language == "en";

    // ---- Step 2: use the recognizer's OWN segmentation ----
    // The official Windows sample reads InkWord nodes from InkAnalyzer. The
    // equivalent here is the segment list RecognizeAsync returns: the English
    // recognizer splits a line into words and reports a box per word, which is
    // exactly what we need. Measured on "Today is a gift": the recognizer
    // returned 4 segments (Today / is / a / gift) while a stroke-gap heuristic
    // merged them into 2 blocks and the Chinese recognizer then read "a gift"
    // as "竹9洲". So: never re-segment by hand when the recognizer already did.
    const std::vector<Segment>& skeleton =
        en_segments.size() >= zh_segments.size() ? en_segments : zh_segments;

    flutter::EncodableList lines_out;
    flutter::EncodableList all_candidates;
    std::string joined;

    // Group segments into rows by vertical overlap, then emit one line per row.
    struct Row {
      std::vector<Segment> items;
      float top;
      float bottom;
    };
    std::vector<Row> rows;
    for (const Segment& seg : skeleton) {
      bool placed = false;
      for (Row& row : rows) {
        const float top = (std::max)(row.top, seg.box.Y);
        const float bottom = (std::min)(row.bottom, seg.box.Y + seg.box.Height);
        const float overlap = bottom - top;
        const float min_h = (std::min)(row.bottom - row.top, seg.box.Height);
        if (overlap > min_h * 0.5f) {
          row.items.push_back(seg);
          row.top = (std::min)(row.top, seg.box.Y);
          row.bottom = (std::max)(row.bottom, seg.box.Y + seg.box.Height);
          placed = true;
          break;
        }
      }
      if (!placed) {
        Row row;
        row.items.push_back(seg);
        row.top = seg.box.Y;
        row.bottom = seg.box.Y + seg.box.Height;
        rows.push_back(row);
      }
    }
    std::sort(rows.begin(), rows.end(),
              [](const Row& a, const Row& b) { return a.top < b.top; });

    for (size_t ri = 0; ri < rows.size(); ++ri) {
      std::vector<Segment>& row = rows[ri].items;
      std::sort(row.begin(), row.end(), [](const Segment& a, const Segment& b) {
        return a.box.X < b.box.X;
      });
      std::string line_text;
      std::string line_by;
      flutter::EncodableList line_candidates;
      // Per-segment records so the UI can offer clickable alternates for one
      // word at a time instead of a flat per-line list.
      flutter::EncodableList line_pieces;
      float line_x0 = row.front().box.X;
      float line_x1 = row.front().box.X + row.front().box.Width;
      for (size_t si = 0; si < row.size(); ++si) {
        const Segment& seg = row[si];
        // Strokes whose centre falls inside this segment box, kept in writing
        // order (ascending index). Sorting by x destroys stroke order and the
        // recognizer degrades badly -- measured: "赛车手" -> "唐车手".
        std::vector<int> indices;
        for (size_t k = 0; k < request.strokes.size(); ++k) {
          const StrokeData& stroke = request.strokes[k];
          if (stroke.points.empty()) {
            continue;
          }
          float min_x = 0, min_y = 0, max_x = 0, max_y = 0;
          StrokeBounds(stroke, &min_x, &min_y, &max_x, &max_y);
          const float cx = (min_x + max_x) * 0.5f;
          const float cy = (min_y + max_y) * 0.5f;
          if (cx >= seg.box.X - 6.0f &&
              cx <= seg.box.X + seg.box.Width + 6.0f &&
              cy >= seg.box.Y - 6.0f &&
              cy <= seg.box.Y + seg.box.Height + 6.0f) {
            indices.push_back(static_cast<int>(k));
          }
        }
        if (indices.empty()) {
          continue;
        }
        std::vector<StrokeData> sub;
        for (const int index : indices) {
          sub.push_back(request.strokes[static_cast<size_t>(index)]);
        }
        flutter::EncodableList zc;
        flutter::EncodableList ec;
        const std::string tz = RecognizeGroup(container, chinese, sub, &zc);
        const std::string te = RecognizeGroup(container, english, sub, &ec);

        // Mixed Chinese/Latin on one page needs a per-segment language pick,
        // because a Windows recognizer container holds exactly ONE default
        // recognizer at a time -- there is no API that reads both languages in
        // one call. So both engines run on every segment and one result is
        // chosen here.
        //
        // The pick uses strokes-per-character, which is a physical property of
        // the script rather than a tuned constant: a Chinese character is built
        // from several strokes (3.5-25 in practice), a Latin letter from one or
        // two (0.8-4). Measured on real pen data:
        //   "a gift"  8 strokes / 3 chars = 2.67 -> Latin  (Chinese read it as
        //                                                   "竹9洲", which has
        //                                                   CJK but cannot be
        //                                                   written in 8 strokes)
        //   "明月"   16 strokes / 2 chars = 8.00 -> Chinese
        //   "gift"    7 strokes / 4 chars = 1.75 -> Latin
        // The user can always override one segment from the candidate list.
        const int stroke_count = static_cast<int>(indices.size());
        const int cjk = CountCjk(tz);
        const int chars_zh = CountChars(tz);
        const int chars_en = CountChars(te);
        const double per_char_zh =
            chars_zh > 0 ? static_cast<double>(stroke_count) / chars_zh : 0.0;
        const double per_char_en =
            chars_en > 0 ? static_cast<double>(stroke_count) / chars_en : 0.0;
        const bool zh_fits = cjk > 0 && per_char_zh >= 3.5 && per_char_zh <= 25.0;
        const bool en_fits =
            !te.empty() && per_char_en >= 0.8 && per_char_en <= 4.0;

        std::string piece;
        std::string by;
        if (force_zh) {
          piece = tz;
          by = "zh";
          for (const auto& v : zc) line_candidates.push_back(v);
        } else if (force_en) {
          piece = te;
          by = "en";
          for (const auto& v : ec) line_candidates.push_back(v);
        } else if (zh_fits) {
          piece = tz;
          by = "zh";
          for (const auto& v : zc) line_candidates.push_back(v);
        } else if (en_fits) {
          piece = te;
          by = "en";
          for (const auto& v : ec) line_candidates.push_back(v);
        } else if (!te.empty()) {
          piece = te;
          by = "en";
          for (const auto& v : ec) line_candidates.push_back(v);
        } else {
          piece = tz;
          by = "zh";
          for (const auto& v : zc) line_candidates.push_back(v);
        }
        {
          flutter::EncodableMap piece_out;
          piece_out[flutter::EncodableValue("text")] =
              flutter::EncodableValue(piece);
          piece_out[flutter::EncodableValue("by")] =
              flutter::EncodableValue(by);
          // Both recognizers' top candidates for this exact segment, so the
          // user can switch a word to the other engine's reading in one click.
          flutter::EncodableList zh_list;
          for (const auto& v : zc) zh_list.push_back(v);
          flutter::EncodableList en_list;
          for (const auto& v : ec) en_list.push_back(v);
          piece_out[flutter::EncodableValue("zhCandidates")] =
              flutter::EncodableValue(zh_list);
          piece_out[flutter::EncodableValue("enCandidates")] =
              flutter::EncodableValue(en_list);
          piece_out[flutter::EncodableValue("strokeCount")] =
              flutter::EncodableValue(stroke_count);
          line_pieces.push_back(flutter::EncodableValue(piece_out));
        }
        if (si > 0) {
          line_text += " ";
        }
        line_text += piece;
        line_by = by;
        line_x0 = (std::min)(line_x0, seg.box.X);
        line_x1 = (std::max)(line_x1, seg.box.X + seg.box.Width);
      }
      if (line_text.empty()) {
        continue;
      }
      if (!joined.empty()) {
        joined += "\n";
      }
      joined += line_text;
      flutter::EncodableMap box_map;
      box_map[flutter::EncodableValue("x")] =
          flutter::EncodableValue(static_cast<double>(line_x0));
      box_map[flutter::EncodableValue("y")] =
          flutter::EncodableValue(static_cast<double>(rows[ri].top));
      box_map[flutter::EncodableValue("w")] =
          flutter::EncodableValue(static_cast<double>(line_x1 - line_x0));
      box_map[flutter::EncodableValue("h")] = flutter::EncodableValue(
          static_cast<double>(rows[ri].bottom - rows[ri].top));
      flutter::EncodableMap line_out;
      line_out[flutter::EncodableValue("text")] =
          flutter::EncodableValue(line_text);
      line_out[flutter::EncodableValue("by")] =
          flutter::EncodableValue(line_by);
      line_out[flutter::EncodableValue("zhText")] =
          flutter::EncodableValue(zh_text);
      line_out[flutter::EncodableValue("enText")] =
          flutter::EncodableValue(en_text);
      line_out[flutter::EncodableValue("candidates")] =
          flutter::EncodableValue(line_candidates);
      line_out[flutter::EncodableValue("pieces")] =
          flutter::EncodableValue(line_pieces);
      line_out[flutter::EncodableValue("blockCount")] =
          flutter::EncodableValue(static_cast<int32_t>(row.size()));
      line_out[flutter::EncodableValue("box")] =
          flutter::EncodableValue(box_map);
      lines_out.push_back(flutter::EncodableValue(line_out));
      for (const flutter::EncodableValue& c : line_candidates) {
        all_candidates.push_back(c);
      }
    }

    flutter::EncodableMap out;
    out[flutter::EncodableValue("ok")] = flutter::EncodableValue(true);
    out[flutter::EncodableValue("text")] = flutter::EncodableValue(joined);
    out[flutter::EncodableValue("lines")] = flutter::EncodableValue(lines_out);
    out[flutter::EncodableValue("lineCount")] =
        flutter::EncodableValue(static_cast<int32_t>(rows.size()));
    out[flutter::EncodableValue("candidates")] =
        flutter::EncodableValue(all_candidates);
    out[flutter::EncodableValue("recognizer")] =
        flutter::EncodableValue(Utf8(chinese.Name()));
    out[flutter::EncodableValue("recognizerIndex")] =
        flutter::EncodableValue(static_cast<int32_t>(chinese_index));
    out[flutter::EncodableValue("recognizerCount")] =
        flutter::EncodableValue(static_cast<int32_t>(recognizers.Size()));
    out[flutter::EncodableValue("strokeCount")] =
        flutter::EncodableValue(static_cast<int32_t>(request.strokes.size()));
    out[flutter::EncodableValue("elapsedMs")] = flutter::EncodableValue(
        static_cast<int64_t>(GetTickCount64() - started));
    return flutter::EncodableValue(out);
  } catch (const winrt::hresult_error& error) {
    return Failure("recognize failed: " + Utf8(error.message()));
  } catch (...) {
    return Failure("recognize failed with an unknown error");
  }
}


bool ReadStrokes(const flutter::EncodableMap& args,
                 std::vector<StrokeData>* strokes) {
  const auto found = args.find(flutter::EncodableValue("strokes"));
  if (found == args.end()) {
    return false;
  }
  const auto* list = std::get_if<flutter::EncodableList>(&found->second);
  if (list == nullptr) {
    return false;
  }
  for (const flutter::EncodableValue& entry : *list) {
    const auto* map = std::get_if<flutter::EncodableMap>(&entry);
    if (map == nullptr) {
      continue;
    }
    StrokeData stroke;
    const auto points_it = map->find(flutter::EncodableValue("points"));
    if (points_it != map->end()) {
      const auto* points = std::get_if<flutter::EncodableList>(&points_it->second);
      if (points != nullptr) {
        for (size_t i = 0; i + 1 < points->size(); i += 2) {
          const auto* x = std::get_if<double>(&(*points)[i]);
          const auto* y = std::get_if<double>(&(*points)[i + 1]);
          if (x == nullptr || y == nullptr) {
            continue;
          }
          stroke.points.push_back(
              {static_cast<float>(*x), static_cast<float>(*y)});
        }
      }
    }
    const auto pressures_it = map->find(flutter::EncodableValue("pressures"));
    if (pressures_it != map->end()) {
      const auto* pressures =
          std::get_if<flutter::EncodableList>(&pressures_it->second);
      if (pressures != nullptr) {
        for (const flutter::EncodableValue& value : *pressures) {
          const auto* pressure = std::get_if<double>(&value);
          stroke.pressures.push_back(
              pressure == nullptr ? 0.5f : static_cast<float>(*pressure));
        }
      }
    }
    if (!stroke.points.empty()) {
      strokes->push_back(std::move(stroke));
    }
  }
  return true;
}

}  // namespace

struct InkRecognizerBridge::Impl {
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel;
  HWND notify = nullptr;
  std::thread worker;

  std::mutex queue_mutex;
  std::condition_variable queue_cv;
  std::deque<Request> queue;
  bool stopping = false;

  std::atomic<int> next_id{1};

  std::mutex pending_mutex;
  std::map<int, std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>>
      pending;
  std::map<int, flutter::EncodableValue> finished;

  std::string status = "inkocr idle";
  int recognized = 0;
  int failed = 0;

  void HandleCall(const flutter::MethodCall<flutter::EncodableValue>& call,
                  std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                      result);
  void RunWorker();
  void Complete(int id);
};

namespace {

InkRecognizerBridge::Impl* g_impl = nullptr;

LRESULT CALLBACK NotifyProc(HWND window, UINT message, WPARAM wparam,
                            LPARAM lparam) {
  if (message == kDoneMessage && g_impl != nullptr) {
    g_impl->Complete(static_cast<int>(wparam));
    return 0;
  }
  return DefWindowProcW(window, message, wparam, lparam);
}

}  // namespace

void InkRecognizerBridge::Impl::HandleCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const std::string& method = call.method_name();
  if (method != "recognize" && method != "recognizers") {
    result->NotImplemented();
    return;
  }
  Request request;
  request.id = next_id.fetch_add(1);
  request.list_only = method == "recognizers";
  if (!request.list_only) {
    const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
    if (args == nullptr) {
      result->Error("bad_args", "recognize expects a map argument");
      return;
    }
    if (!ReadStrokes(*args, &request.strokes)) {
      result->Error("bad_args", "recognize expects a strokes list");
      return;
    }
    const auto language_it = args->find(flutter::EncodableValue("language"));
    if (language_it != args->end()) {
      const auto* language = std::get_if<std::string>(&language_it->second);
      if (language != nullptr) {
        request.language = *language;
      }
    }
  }
  {
    std::lock_guard<std::mutex> lock(pending_mutex);
    pending[request.id] = std::move(result);
  }
  {
    std::lock_guard<std::mutex> lock(queue_mutex);
    queue.push_back(std::move(request));
  }
  queue_cv.notify_one();
}

void InkRecognizerBridge::Impl::RunWorker() {
  bool apartment = false;
  try {
    winrt::init_apartment(winrt::apartment_type::multi_threaded);
    apartment = true;
  } catch (...) {
    apartment = false;
  }
  for (;;) {
    Request request;
    {
      std::unique_lock<std::mutex> lock(queue_mutex);
      queue_cv.wait(lock, [this] { return stopping || !queue.empty(); });
      if (queue.empty()) {
        break;
      }
      request = std::move(queue.front());
      queue.pop_front();
    }
    flutter::EncodableValue value =
        request.list_only ? DescribeRecognizers() : Recognize(request);
    {
      std::lock_guard<std::mutex> lock(pending_mutex);
      finished[request.id] = value;
    }
    if (notify != nullptr) {
      PostMessageW(notify, kDoneMessage, static_cast<WPARAM>(request.id), 0);
    }
  }
  if (apartment) {
    try {
      winrt::uninit_apartment();
    } catch (...) {
    }
  }
}

void InkRecognizerBridge::Impl::Complete(int id) {
  std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result;
  flutter::EncodableValue value;
  {
    std::lock_guard<std::mutex> lock(pending_mutex);
    const auto pending_it = pending.find(id);
    if (pending_it == pending.end()) {
      return;
    }
    result = std::move(pending_it->second);
    pending.erase(pending_it);
    const auto finished_it = finished.find(id);
    if (finished_it != finished.end()) {
      value = finished_it->second;
      finished.erase(finished_it);
    }
  }
  bool ok = false;
  if (const auto* map = std::get_if<flutter::EncodableMap>(&value)) {
    const auto ok_it = map->find(flutter::EncodableValue("ok"));
    if (ok_it != map->end()) {
      const auto* flag = std::get_if<bool>(&ok_it->second);
      ok = flag != nullptr && *flag;
    }
  }
  if (ok) {
    recognized++;
  } else {
    failed++;
  }
  char buffer[160];
  snprintf(buffer, sizeof(buffer), "inkocr ready ok=%d fail=%d", recognized,
           failed);
  status = buffer;
  if (result) {
    result->Success(value);
  }
}

InkRecognizerBridge::InkRecognizerBridge() : impl_(std::make_unique<Impl>()) {}

InkRecognizerBridge::~InkRecognizerBridge() { Stop(); }

bool InkRecognizerBridge::Start(flutter::BinaryMessenger* messenger) {
  if (messenger == nullptr) {
    impl_->status = "inkocr no messenger";
    return false;
  }
  impl_->channel =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, kChannelName, &flutter::StandardMethodCodec::GetInstance());
  impl_->channel->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) { impl_->HandleCall(call, std::move(result)); });

  WNDCLASSW window_class = {};
  window_class.lpfnWndProc = NotifyProc;
  window_class.hInstance = GetModuleHandleW(nullptr);
  window_class.lpszClassName = kNotifyClass;
  RegisterClassW(&window_class);
  impl_->notify = CreateWindowExW(0, kNotifyClass, L"", 0, 0, 0, 0, 0,
                                  HWND_MESSAGE, nullptr, window_class.hInstance,
                                  nullptr);
  if (impl_->notify == nullptr) {
    impl_->status = "inkocr no notify window";
    impl_->channel.reset();
    return false;
  }

  g_impl = impl_.get();
  impl_->worker = std::thread([this] { impl_->RunWorker(); });
  impl_->status = "inkocr ready";
  return true;
}

void InkRecognizerBridge::Stop() {
  if (impl_ == nullptr) {
    return;
  }
  {
    std::lock_guard<std::mutex> lock(impl_->queue_mutex);
    impl_->stopping = true;
  }
  impl_->queue_cv.notify_all();
  if (impl_->worker.joinable()) {
    impl_->worker.join();
  }
  std::map<int, std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>>
      abandoned;
  {
    std::lock_guard<std::mutex> lock(impl_->pending_mutex);
    abandoned.swap(impl_->pending);
    impl_->finished.clear();
  }
  for (auto& entry : abandoned) {
    entry.second->Error("stopped", "ink recognizer bridge stopped");
  }
  if (g_impl == impl_.get()) {
    g_impl = nullptr;
  }
  if (impl_->notify != nullptr) {
    DestroyWindow(impl_->notify);
    impl_->notify = nullptr;
  }
  UnregisterClassW(kNotifyClass, GetModuleHandleW(nullptr));
  impl_->channel.reset();
}

const std::string& InkRecognizerBridge::status() const { return impl_->status; }
