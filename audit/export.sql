\pset format unaligned
\pset tuples_only on
SELECT json_build_object(
  'questions', (SELECT json_agg(json_build_object(
      'id', q.id, 'subject', s.name, 'lesson', l.name, 'lesson_type', q.lesson_type, 'category', q.category,
      'active', q.is_active, 'q', q.question_text, 'A', q.option_a, 'B', q.option_b, 'C', q.option_c, 'D', q.option_d,
      'correct', q.correct_option, 'exp', q.explanation, 'law', q.law_note, 'passage_id', q.passage_id, 'upload_id', q.upload_id,
      'media', (SELECT json_object_agg(m.slot, json_build_object('h', left(m.hash, 16), 'mime', m.mime, 'size', octet_length(m.data)))
                FROM question_media m WHERE m.question_id = q.id)) ORDER BY q.id)
    FROM questions q JOIN subjects s ON s.id = q.subject_id LEFT JOIN lessons l ON l.id = q.lesson_id),
  'passages', (SELECT json_agg(json_build_object('id', p.id, 'text', p.passage_text, 'h', left(p.image_hash, 16),
      'size', octet_length(p.image_data)) ORDER BY p.id) FROM passages p),
  'uploads', (SELECT json_agg(json_build_object('id', u.id, 'file', u.filename, 'at', u.created_at) ORDER BY u.id) FROM question_uploads u)
);
