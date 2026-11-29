// Module chuẩn hóa và xác thực dữ liệu phản hồi từ AI phía server

const PROHIBITED_SUBJECT_NAMES = new Set([
  "thứ",
  "thứ hai",
  "thứ 2",
  "thứ ba",
  "thứ 3",
  "thứ tư",
  "thứ 4",
  "thứ năm",
  "thứ 5",
  "thứ sáu",
  "thứ 6",
  "thứ bảy",
  "thứ 7",
  "chủ nhật",
  "t2",
  "t3",
  "t4",
  "t5",
  "t6",
  "t7",
  "cn",
  "buổi",
  "sáng",
  "chiều",
  "tối",
  "tiết",
  "stt",
  "hp",
  "mã hp",
  "tên hp",
  "học phần",
  "giảng viên",
  "gv",
  "phòng",
  "phòng học",
  "hình thức",
  "thời khóa biểu",
  "lịch học",
  "tuần",
  "ngày",
]);

export interface NormalizedClass {
  subject: string;
  classDate: string | null;
  weekday: number | null;
  session: "morning" | "afternoon" | "evening" | null;
  startPeriod: number | null;
  endPeriod: number | null;
  startTime: string | null;
  endTime: string | null;
  teacher: string | null;
  location: string | null;
  format: "offline" | "online" | "hybrid" | null;
  notes: string | null;
  confidence: number;
  needsReview: boolean;
  reviewReasons: string[];
}

export interface NormalizedWeek {
  startDate: string | null;
  endDate: string | null;
  weekNumber: number | null;
  classes: NormalizedClass[];
}

export interface NormalizedTimetableResult {
  success: boolean;
  message: string;
  weeks: NormalizedWeek[];
  warnings: string[];
  summary: {
    totalDetected: number;
    validCount: number;
    needsReviewCount: number;
    ignoredCount: number;
  };
}

export function validateAndNormalizeAiResponse(raw: any): NormalizedTimetableResult {
  const warnings: string[] = Array.isArray(raw?.warnings)
    ? raw.warnings.map((w: any) => String(w).trim()).filter(Boolean)
    : [];

  const rawWeeks = Array.isArray(raw?.weeks) ? raw.weeks : [];
  const normalizedWeeks: NormalizedWeek[] = [];

  let totalDetected = 0;
  let validCount = 0;
  let needsReviewCount = 0;
  let ignoredCount = 0;

  for (const w of rawWeeks) {
    const rawClasses = Array.isArray(w?.classes) ? w.classes : [];
    const normalizedClasses: NormalizedClass[] = [];

    for (const c of rawClasses) {
      let subject = typeof c?.subject === "string" ? c.subject.trim() : "";
      
      // Lọc bỏ tiền tố HP:, Học phần: nếu Gemini chưa lọc hết
      subject = subject.replace(/^(?:HP|Học\s*phần|Tên\s*HP|Môn\s*học|Môn)\s*[:\.\-]\s*/i, "").trim();

      // Kiểm tra tên môn học rác / tiêu đề
      if (!subject || PROHIBITED_SUBJECT_NAMES.has(subject.toLowerCase())) {
        ignoredCount++;
        continue;
      }

      // Chuẩn hóa ngày (YYYY-MM-DD)
      let classDate: string | null = null;
      if (typeof c?.classDate === "string" && /^\d{4}-\d{2}-\d{2}$/.test(c.classDate.trim())) {
        classDate = c.classDate.trim();
      }

      // Chuẩn hóa thứ trong tuần (1..7)
      let weekday: number | null = null;
      const parsedWeekday = Number(c?.weekday);
      if (parsedWeekday >= 1 && parsedWeekday <= 7) {
        weekday = parsedWeekday;
      }

      // Chuẩn hóa buổi
      let session: "morning" | "afternoon" | "evening" | null = null;
      const s = String(c?.session || "").toLowerCase();
      if (s.includes("morn") || s.includes("sáng")) session = "morning";
      else if (s.includes("after") || s.includes("chiều")) session = "afternoon";
      else if (s.includes("even") || s.includes("tối")) session = "evening";

      // Chuẩn hóa tiết học
      let startPeriod: number | null = null;
      let endPeriod: number | null = null;
      if (c?.startPeriod != null && Number(c.startPeriod) > 0) {
        startPeriod = Number(c.startPeriod);
      }
      if (c?.endPeriod != null && Number(c.endPeriod) > 0) {
        endPeriod = Number(c.endPeriod);
      }

      // Chuẩn hóa giờ đồng hồ
      let startTime: string | null = null;
      let endTime: string | null = null;
      if (typeof c?.startTime === "string" && /^\d{1,2}:\d{2}$/.test(c.startTime.trim())) {
        startTime = c.startTime.trim();
      }
      if (typeof c?.endTime === "string" && /^\d{1,2}:\d{2}$/.test(c.endTime.trim())) {
        endTime = c.endTime.trim();
      }

      // Chuẩn hóa độ tin cậy (0..1)
      let confidence = Number(c?.confidence);
      if (isNaN(confidence) || confidence < 0) confidence = 0.5;
      if (confidence > 1) confidence = 1.0;

      const reviewReasons: string[] = Array.isArray(c?.reviewReasons)
        ? c.reviewReasons.map((r: any) => String(r).trim()).filter(Boolean)
        : [];

      let needsReview = Boolean(c?.needsReview);

      if (weekday === null) {
        needsReview = true;
        reviewReasons.push("Chưa xác định được Thứ trong tuần");
      }
      if (classDate === null) {
        needsReview = true;
        reviewReasons.push("Chưa xác định được ngày học cụ thể");
      }
      if (startTime === null || endTime === null) {
        needsReview = true;
        if (startPeriod !== null && endPeriod !== null) {
          reviewReasons.push(`Chưa có giờ cụ thể (Tiết ${startPeriod}-${endPeriod})`);
        } else {
          reviewReasons.push("Thiếu thông tin giờ học");
        }
      }

      const normalizedItem: NormalizedClass = {
        subject,
        classDate,
        weekday,
        session,
        startPeriod,
        endPeriod,
        startTime,
        endTime,
        teacher: typeof c?.teacher === "string" && c.teacher.trim() ? c.teacher.trim() : null,
        location: typeof c?.location === "string" && c.location.trim() ? c.location.trim() : null,
        format: c?.format === "online" ? "online" : c?.format === "hybrid" ? "hybrid" : "offline",
        notes: typeof c?.notes === "string" && c.notes.trim() ? c.notes.trim() : null,
        confidence,
        needsReview,
        reviewReasons,
      };

      normalizedClasses.push(normalizedItem);
      totalDetected++;

      if (needsReview) {
        needsReviewCount++;
      } else {
        validCount++;
      }
    }

    if (normalizedClasses.length > 0) {
      let startDate: string | null = null;
      let endDate: string | null = null;
      if (typeof w?.startDate === "string" && /^\d{4}-\d{2}-\d{2}$/.test(w.startDate.trim())) {
        startDate = w.startDate.trim();
      }
      if (typeof w?.endDate === "string" && /^\d{4}-\d{2}-\d{2}$/.test(w.endDate.trim())) {
        endDate = w.endDate.trim();
      }

      normalizedWeeks.push({
        startDate,
        endDate,
        weekNumber: w?.weekNumber ? Number(w.weekNumber) : null,
        classes: normalizedClasses,
      });
    }
  }

  const success = totalDetected > 0;
  const message = success
    ? `Đã phân tích thành công ${totalDetected} buổi học (${validCount} hợp lệ, ${needsReviewCount} cần xác nhận)`
    : "Không tìm thấy buổi học hợp lệ trong hình ảnh.";

  return {
    success,
    message,
    weeks: normalizedWeeks,
    warnings,
    summary: {
      totalDetected,
      validCount,
      needsReviewCount,
      ignoredCount,
    },
  };
}

// ----------------------------------------------------------------------------
// CHUẨN HÓA DỮ LIỆU LỊCH THI (PHASE 7B.1)
// ----------------------------------------------------------------------------

export interface NormalizedExamItem {
  subjectName: string;
  examDate: string;
  startTime: string;
  endTime?: string;
  location?: string;
  format?: string;
  notes?: string;
  needsReview: boolean;
  reviewReasons: string[];
}

export interface NormalizedExamResult {
  success: boolean;
  message: string;
  title?: string;
  exams: NormalizedExamItem[];
  warnings: string[];
}

export function validateAndNormalizeExamResponse(raw: any): NormalizedExamResult {
  const warnings: string[] = Array.isArray(raw?.warnings)
    ? raw.warnings.map((w: any) => String(w).trim()).filter(Boolean)
    : [];

  const rawExams = Array.isArray(raw?.exams) ? raw.exams : [];
  const normalizedExams: NormalizedExamItem[] = [];

  for (const item of rawExams) {
    if (!item || typeof item !== "object") continue;

    let subjectName = String(item.subjectName || item.subject || item.name || "").trim();
    // Bỏ tiền tố mã môn / tên môn
    subjectName = subjectName.replace(/^(HP|Học phần|Môn|Môn thi)[:\s-]*/i, "").trim();

    if (!subjectName || PROHIBITED_SUBJECT_NAMES.has(subjectName.toLowerCase())) {
      continue;
    }

    let examDate = String(item.examDate || item.date || "").trim();
    // Chuẩn hóa định dạng DD/MM/YYYY sang YYYY-MM-DD
    if (/^\d{1,2}[\/-]\d{1,2}[\/-]\d{4}$/.test(examDate)) {
      const parts = examDate.split(/[\/-]/);
      const d = parts[0].padStart(2, "0");
      const m = parts[1].padStart(2, "0");
      const y = parts[2];
      examDate = `${y}-${m}-${d}`;
    }

    let startTime = String(item.startTime || item.start || "").trim();
    // Chuẩn hóa 7h30 -> 07:30 hoặc 7:30 -> 07:30
    startTime = startTime.replace(/h/i, ":");
    if (/^\d{1}:\d{2}$/.test(startTime)) {
      startTime = `0${startTime}`;
    }

    let endTime = String(item.endTime || item.end || "").trim();
    endTime = endTime.replace(/h/i, ":");
    if (/^\d{1}:\d{2}$/.test(endTime)) {
      endTime = `0${endTime}`;
    }

    const location = String(item.location || item.room || "").trim();
    const format = String(item.format || "").trim();
    const notes = String(item.notes || "").trim();

    const reviewReasons: string[] = Array.isArray(item.reviewReasons)
      ? item.reviewReasons.map((r: any) => String(r).trim()).filter(Boolean)
      : [];

    let needsReview = item.needsReview === true;

    if (!examDate || !/^\d{4}-\d{2}-\d{2}$/.test(examDate)) {
      needsReview = true;
      reviewReasons.push("Chưa có ngày thi cụ thể");
    }

    if (!startTime || !/^\d{2}:\d{2}$/.test(startTime)) {
      needsReview = true;
      reviewReasons.push("Chưa có giờ thi bắt đầu");
    }

    normalizedExams.push({
      subjectName,
      examDate,
      startTime,
      endTime: endTime || undefined,
      location: location || undefined,
      format: format || undefined,
      notes: notes || undefined,
      needsReview,
      reviewReasons,
    });
  }

  const success = normalizedExams.length > 0;
  const message = success
    ? `Đã nhận diện thành công ${normalizedExams.length} buổi thi.`
    : "Không tìm thấy thông tin lịch thi nào trong hình ảnh.";

  return {
    success,
    message,
    title: raw?.title ? String(raw.title).trim() : undefined,
    exams: normalizedExams,
    warnings,
  };
}

// ----------------------------------------------------------------------------
// CHUẨN HÓA DANH SÁCH MÔN HỌC (PHASE 7B.1)
// ----------------------------------------------------------------------------

export interface NormalizedSubjectItem {
  name: string;
}

export interface NormalizedSubjectResult {
  success: boolean;
  message: string;
  title?: string;
  subjects: NormalizedSubjectItem[];
  warnings: string[];
}

export function validateAndNormalizeSubjectResponse(raw: any): NormalizedSubjectResult {
  const warnings: string[] = Array.isArray(raw?.warnings)
    ? raw.warnings.map((w: any) => String(w).trim()).filter(Boolean)
    : [];

  const rawSubjects = Array.isArray(raw?.subjects) ? raw.subjects : [];
  const normalizedSubjects: NormalizedSubjectItem[] = [];
  const seen = new Set<string>();

  for (const item of rawSubjects) {
    let name = "";
    if (typeof item === "string") {
      name = item.trim();
    } else if (item && typeof item === "object") {
      name = String(item.name || item.subjectName || item.subject || "").trim();
    }

    // Lược bỏ số thứ tự đầu dòng (ví dụ: "1. Giải tích 1" -> "Giải tích 1")
    name = name.replace(/^\d+[\.\-\)]\s*/, "").trim();

    // Lược bỏ tiền tố "Môn:", "HP:"
    name = name.replace(/^(HP|Học phần|Môn)[:\s-]*/i, "").trim();

    const lower = name.toLowerCase();
    if (!name || name.length < 2 || PROHIBITED_SUBJECT_NAMES.has(lower) || seen.has(lower)) {
      continue;
    }

    seen.add(lower);
    normalizedSubjects.push({ name });
  }

  const success = normalizedSubjects.length > 0;
  const message = success
    ? `Đã nhận diện thành công ${normalizedSubjects.length} môn học.`
    : "Không tìm thấy danh sách môn học trong hình ảnh.";

  return {
    success,
    message,
    title: raw?.title ? String(raw.title).trim() : undefined,
    subjects: normalizedSubjects,
    warnings,
  };
}

// ----------------------------------------------------------------------------
// CHUẨN HÓA KẾ HOẠCH ÔN THI (PHASE 7C)
// ----------------------------------------------------------------------------

export interface NormalizedProposedSession {
  slotId: string;
  subjectId: string;
  subjectName: string;
  sessionNumber: number;
  title: string;
  content: string;
  date: string;
  startTime: string;
  endTime: string;
  estimatedMinutes: number;
  notes?: string;
}

export interface NormalizedUnfulfilledRequest {
  subjectName: string;
  requestedSessions: number;
  scheduledSessions: number;
  reason: string;
}

export interface NormalizedStudyPlanResult {
  success: boolean;
  message: string;
  planName: string;
  overview: string;
  sessions: NormalizedProposedSession[];
  unfulfilledRequests: NormalizedUnfulfilledRequest[];
  warnings: string[];
}

export function validateAndNormalizeStudyPlanResponse(
  raw: any,
  availableSlots?: Array<{ slotId: string; date: string; startTime: string; endTime: string }>
): NormalizedStudyPlanResult {
  const warnings: string[] = Array.isArray(raw?.warnings)
    ? raw.warnings.map((w: any) => String(w).trim()).filter(Boolean)
    : [];

  const rawSessions = Array.isArray(raw?.sessions) ? raw.sessions : [];
  const normalizedSessions: NormalizedProposedSession[] = [];
  const usedSlotIds = new Set<string>();

  // Bản đồ slot hợp lệ để đối soát nhanh nếu availableSlots được cung cấp
  const validSlotMap = new Map<string, { date: string; startTime: string; endTime: string }>();
  if (Array.isArray(availableSlots)) {
    for (const s of availableSlots) {
      if (s?.slotId) {
        validSlotMap.set(s.slotId, {
          date: String(s.date || "").trim(),
          startTime: String(s.startTime || "").trim(),
          endTime: String(s.endTime || "").trim(),
        });
      }
    }
  }

  for (const item of rawSessions) {
    if (!item || typeof item !== "object") continue;

    const slotId = String(item.slotId || "").trim();
    const subjectId = String(item.subjectId || "").trim();
    const subjectName = String(item.subjectName || "").trim();
    const sessionNumber = Number(item.sessionNumber) || (normalizedSessions.length + 1);
    let title = String(item.title || "").trim();
    let content = String(item.content || "").trim();
    let date = String(item.date || "").trim();
    let startTime = String(item.startTime || "").trim();
    let endTime = String(item.endTime || "").trim();
    const notes = String(item.notes || "").trim();

    // Chuẩn hóa định dạng thời gian
    startTime = startTime.replace(/h/i, ":");
    if (/^\d{1}:\d{2}$/.test(startTime)) startTime = `0${startTime}`;
    endTime = endTime.replace(/h/i, ":");
    if (/^\d{1}:\d{2}$/.test(endTime)) endTime = `0${endTime}`;

    // Nếu slotId nằm trong danh sách slot hợp lệ, ưu tiên dữ liệu từ slot hợp lệ để đảm bảo an toàn tuyệt đối
    if (validSlotMap.has(slotId)) {
      const canonicalSlot = validSlotMap.get(slotId)!;
      if (canonicalSlot.date) date = canonicalSlot.date;
      if (canonicalSlot.startTime) startTime = canonicalSlot.startTime;
      if (canonicalSlot.endTime) endTime = canonicalSlot.endTime;
    }

    // Kiểm tra định dạng ngày và giờ
    if (!/^\d{4}-\d{2}-\d{2}$/.test(date) || !/^\d{2}:\d{2}$/.test(startTime) || !/^\d{2}:\d{2}$/.test(endTime)) {
      warnings.push(`Buổi ôn "${title || subjectName}" bị loại bỏ do định dạng ngày/giờ không hợp lệ (${date} ${startTime}-${endTime}).`);
      continue;
    }

    // Chống trùng slotId trong cùng một kế hoạch
    if (slotId && usedSlotIds.has(slotId)) {
      warnings.push(`Khung giờ "${slotId}" bị gán trùng cho nhiều buổi học. Chỉ giữ buổi đầu tiên.`);
      continue;
    }
    if (slotId) {
      usedSlotIds.add(slotId);
    }

    // Tính thời lượng phút dự kiến
    let estimatedMinutes = Number(item.estimatedMinutes) || 0;
    if (estimatedMinutes <= 0) {
      const sParts = startTime.split(":");
      const eParts = endTime.split(":");
      const sMin = Number(sParts[0]) * 60 + Number(sParts[1]);
      const eMin = Number(eParts[0]) * 60 + Number(eParts[1]);
      estimatedMinutes = eMin > sMin ? eMin - sMin : 90;
    }

    if (!title) {
      title = `Buổi ${sessionNumber}: Ôn tập ${subjectName}`;
    }
    if (!content) {
      content = `Ôn tập kiến thức trọng tâm môn ${subjectName}`;
    }

    normalizedSessions.push({
      slotId: slotId || `slot_${date}_${startTime.replace(":", "")}`,
      subjectId: subjectId || "subj_general",
      subjectName: subjectName || "Môn học",
      sessionNumber,
      title,
      content,
      date,
      startTime,
      endTime,
      estimatedMinutes,
      notes: notes || undefined,
    });
  }

  // Sắp xếp các buổi theo ngày rồi đến giờ bắt đầu
  normalizedSessions.sort((a, b) => {
    const dComp = a.date.localeCompare(b.date);
    if (dComp !== 0) return dComp;
    return a.startTime.localeCompare(b.startTime);
  });

  // Chuẩn hóa unfulfilledRequests
  const rawUnfulfilled = Array.isArray(raw?.unfulfilledRequests) ? raw.unfulfilledRequests : [];
  const normalizedUnfulfilled: NormalizedUnfulfilledRequest[] = [];
  for (const item of rawUnfulfilled) {
    if (!item || typeof item !== "object") continue;
    const subName = String(item.subjectName || "").trim();
    if (!subName) continue;
    normalizedUnfulfilled.push({
      subjectName: subName,
      requestedSessions: Number(item.requestedSessions) || 0,
      scheduledSessions: Number(item.scheduledSessions) || 0,
      reason: String(item.reason || "Không đủ khung giờ trống trước ngày thi.").trim(),
    });
  }

  const success = normalizedSessions.length > 0;
  const message = success
    ? `Đã đề xuất thành công ${normalizedSessions.length} buổi ôn tập.`
    : "Không thể xếp được buổi ôn thi nào. Vui lòng kiểm tra lại khung giờ trống.";

  return {
    success,
    message,
    planName: raw?.planName ? String(raw.planName).trim() : "Kế hoạch ôn thi",
    overview: raw?.overview ? String(raw.overview).trim() : "Kế hoạch ôn tập phân bổ theo các khung giờ trống khả dụng.",
    sessions: normalizedSessions,
    unfulfilledRequests: normalizedUnfulfilled,
    warnings,
  };
}

