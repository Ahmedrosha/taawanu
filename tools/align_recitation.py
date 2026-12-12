"""توقيت الآيات في تلاوة متسجلة سورة سورة (ملف لكل سورة).

بيحوّل التلاوة لنص بموديل Whisper متدرّب على القرآن (بتوقيت لكل كلمة)، وبعدين يطابق الحروف
على نص المصحف عشان يعرف كل آية بتبدأ إمتى. الناتج: لكل سورة [[آية، بداية ms، نهاية ms], ...]
والآية ٠ = البسملة قبل أول السورة (لو القارئ قراها).

python3 tools/align_recitation.py BASE_URL 1 97 112   (BASE_URL/001.mp3 ...)
"""
import difflib, json, os, re, subprocess, sys, tempfile, unicodedata

MODEL = os.environ.get('ALIGN_MODEL', 'tarteel-ai/whisper-base-ar-quran')

QURAN = json.load(open(os.path.join(os.path.dirname(__file__), '..', 'assets', 'quran', 'quran.json')))

_MAP = {'ٱ': 'ا', 'أ': 'ا', 'إ': 'ا', 'آ': 'ا', 'ى': 'ي', 'ی': 'ي', 'ئ': 'ي', 'ؤ': 'و', 'ة': 'ه', 'ک': 'ك', 'ۀ': 'ه'}


def letters(text):
    """الحروف بس (من غير تشكيل ولا علامات وقف)، بشكل موحّد عشان المطابقة."""
    out = []
    for ch in text:
        ch = _MAP.get(ch, ch)
        if 'ء' <= ch <= 'ي' and ch != 'ـ':
            out.append(ch)
    s = ''.join(out)
    return s.replace('ء', '')


def words_of(text):
    return [w for w in (letters(x) for x in text.split()) if w]


def reference(surah, basmala=True):
    """كلمات السورة بالترتيب، ولكل كلمة رقم آيتها (٠ = البسملة)."""
    ayahs = QURAN['surahs'][surah - 1]
    ref = []
    if basmala and surah not in (1, 9):
        ref += [(w, 0) for w in words_of(QURAN['basmala'])]
    for i, a in enumerate(ayahs, 1):
        ref += [(w, i) for w in words_of(a)]
    return ref, len(ayahs)


_pipe = None


def transcribe(path):
    global _pipe
    if _pipe is None:
        from transformers import GenerationConfig, WhisperForConditionalGeneration, WhisperProcessor, pipeline
        # الموديلات المتدرّبة على القرآن ساعات ناقصها إعدادات التوقيت: بناخدها من Whisper الأصلي بنفس الحجم.
        size = next((x for x in ('tiny', 'base', 'small', 'medium', 'large-v3', 'large') if x in MODEL.split('/')[-1]), 'base')
        model = WhisperForConditionalGeneration.from_pretrained(MODEL)
        model.generation_config = GenerationConfig.from_pretrained(f'openai/whisper-{size}')
        proc = WhisperProcessor.from_pretrained(MODEL)
        _pipe = pipeline('automatic-speech-recognition', model=model, tokenizer=proc.tokenizer, feature_extractor=proc.feature_extractor,
                         chunk_length_s=30, stride_length_s=5, device='cpu')
    res = _pipe(path, return_timestamps='word', generate_kwargs={'language': 'arabic', 'task': 'transcribe'})
    out = []
    for c in res.get('chunks', []):
        t0, t1 = c['timestamp']
        if t0 is None:
            continue
        if t1 is None:
            t1 = t0 + 0.3
        for w in words_of(c['text']):
            out.append((w, t0, t1))
    return out


def align(surah, path):
    ref, n = reference(surah)
    hyp = transcribe(path)
    # حرف بحرف: كل حرف في النص المتعرّف عليه بوقت (موزّع على طول الكلمة).
    hchars, htimes = [], []
    for w, t0, t1 in hyp:
        for k, ch in enumerate(w):
            hchars.append(ch)
            htimes.append(t0 + (t1 - t0) * k / max(len(w), 1))
    rchars, rayah = [], []
    for w, a in ref:
        for ch in w:
            rchars.append(ch)
            rayah.append(a)
    sm = difflib.SequenceMatcher(None, ''.join(rchars), ''.join(hchars), autojunk=False)
    rtime = [None] * len(rchars)
    matched = 0
    for b in sm.get_matching_blocks():
        for k in range(b.size):
            rtime[b.a + k] = htimes[b.b + k]
        matched += b.size
    # بداية كل آية = وقت أول حرف متطابق فيها (أو تقدير بين اللي قبلها واللي بعدها).
    first = {}
    for i, a in enumerate(rayah):
        if a not in first:
            first[a] = i
    starts = {}
    for a, i in first.items():
        j = i
        while j < len(rchars) and rayah[j] == a and rtime[j] is None:
            j += 1
        if j < len(rchars) and rayah[j] == a:
            # نرجع بالوقت على قد الحروف اللي اتفوّتت في أول الآية.
            starts[a] = max(0.0, rtime[j] - 0.06 * (j - i))
    ayah_ids = sorted(first)
    # الآيات اللي ملهاش ولا حرف متطابق: بالنسبة بين جيرانها.
    for idx, a in enumerate(ayah_ids):
        if a in starts:
            continue
        prev = next((starts[b] for b in reversed(ayah_ids[:idx]) if b in starts), 0.0)
        nxt = next((starts[b] for b in ayah_ids[idx + 1:] if b in starts), None)
        starts[a] = prev if nxt is None else (prev + nxt) / 2
    dur = float(subprocess.check_output(['ffprobe', '-v', 'error', '-show_entries', 'format=duration', '-of', 'csv=p=0', path]).strip())
    seq = [(a, starts[a]) for a in ayah_ids]
    # البداية لازم تزيد دايمًا.
    for k in range(1, len(seq)):
        if seq[k][1] <= seq[k - 1][1]:
            seq[k] = (seq[k][0], seq[k - 1][1] + 0.2)
    rows = []
    for k, (a, s) in enumerate(seq):
        e = seq[k + 1][1] if k + 1 < len(seq) else dur
        rows.append([a, int(s * 1000), int(e * 1000)])
    direct = sum(1 for a in ayah_ids if any(rayah[i] == a and rtime[i] is not None for i in range(first[a], min(first[a] + 3, len(rchars)))))
    stats = {
        'surah': surah, 'ayahs': n, 'duration_s': round(dur, 1),
        'char_match': round(matched / max(len(rchars), 1), 3),
        'ayah_starts_matched': f'{direct}/{len(ayah_ids)}',
        'has_basmala': 0 in first and 0 in starts and rtime[first[0]] is not None,
    }
    return rows, stats


CTC_MODEL = os.environ.get('CTC_MODEL', 'jonatasgrosman/wav2vec2-large-xlsr-53-arabic')
_ctc = None


def load_audio(path):
    import numpy as np
    raw = subprocess.check_output(['ffmpeg', '-loglevel', 'error', '-i', path, '-f', 'f32le', '-ac', '1', '-ar', '16000', '-'])
    return np.frombuffer(raw, dtype=np.float32)


def align_ctc(surah, path):
    """بالبسملة ومن غيرها، وبناخد الأوضح (القارئ ساعات مبيقراش البسملة في أول السورة)."""
    rows, st = _align_ctc(surah, path, True)
    if surah in (1, 9):
        return rows, st
    rows2, st2 = _align_ctc(surah, path, False)
    st['conf_without_basmala'] = st2['mean_token_conf']
    if st2['mean_token_conf'] > st['mean_token_conf']:
        st2['conf_with_basmala'] = st['mean_token_conf']
        return rows2, st2
    return rows, st


_em_cache = {}


def _align_ctc(surah, path, basmala):
    """مطابقة إجبارية (CTC forced alignment) على نص المصحف نفسه: كل كلمة لازم تاخد مكان، فمفيش آية بتضيع."""
    global _ctc
    import torch, torchaudio
    from transformers import Wav2Vec2ForCTC, Wav2Vec2Processor
    if _ctc is None:
        proc = Wav2Vec2Processor.from_pretrained(CTC_MODEL)
        model = Wav2Vec2ForCTC.from_pretrained(CTC_MODEL).eval()
        vocab = proc.tokenizer.get_vocab()
        print('VOCAB', ''.join(sorted(k for k in vocab if len(k) == 1)), flush=True)
        _ctc = (proc, model, vocab)
    proc, model, vocab = _ctc
    if path in _em_cache:
        em, dur = _em_cache[path]
    else:
        em, dur = _emissions(path, proc, model)
        _em_cache.clear()
        _em_cache[path] = (em, dur)
    return _force(surah, em, dur, vocab, proc, basmala)


def _emissions(path, proc, model):
    import torch
    audio = load_audio(path)
    dur = len(audio) / 16000
    # الإشارة على أجزاء ٢٠ ثانية (عشان الذاكرة)، والاحتمالات بتتلزق ورا بعض.
    parts = []
    step = 16000 * 20
    with torch.inference_mode():
        for k in range(0, len(audio), step):
            chunk = audio[k:k + step]
            if len(chunk) < 400:
                continue
            inp = proc(chunk, sampling_rate=16000, return_tensors='pt').input_values
            parts.append(torch.log_softmax(model(inp).logits[0], dim=-1))
    return torch.cat(parts), dur


def _force(surah, em, dur, vocab, proc, basmala):
    """المطابقة الإجبارية. السور الطويلة بتتعمل على دفعات (كام كلمة في المرة) عشان الذاكرة:
    كل دفعة بنقبل منها الكلمات إلا آخر شوية، ونكمّل من أول كلمة ما اتقبلتش."""
    import torch, torchaudio
    T = em.shape[0]
    frame = dur / T
    ref, n = reference(surah, basmala)
    sep = vocab.get('|')
    blank = proc.tokenizer.pad_token_id
    words = []  # (رقم الكلمة، رموزها)
    for wi, (w, _) in enumerate(ref):
        ids = [vocab[c] for c in w if c in vocab]
        if ids:
            words.append((wi, ids))
    total_tok = sum(len(x) + 1 for _, x in words)
    per_tok = T / max(total_tok, 1)
    word_start, word_score = {}, []
    BLOCK, KEEP_BACK = 120, 15
    pos, start = 0, 0
    while pos < len(words):
        last = pos + BLOCK >= len(words)
        block = words[pos:] if last else words[pos:pos + BLOCK]
        targets, owner = [], []
        for k, (wi, ids) in enumerate(block):
            if targets and sep is not None:
                targets.append(sep)
                owner.append(-1)
            targets += ids
            owner += [k] * len(ids)
        win = T - start if last else min(T - start, int(len(targets) * per_tok * 1.8) + 400)
        if win < len(targets):
            win = T - start
        seg = em[start:start + win]
        ali, scores = torchaudio.functional.forced_align(seg[None], torch.tensor([targets], dtype=torch.int32), blank=blank)
        spans = torchaudio.functional.merge_tokens(ali[0], scores[0].exp())
        bstart, bscore = {}, {}
        for tok, sp in enumerate(spans):
            k = owner[tok]
            if k < 0:
                continue
            bstart.setdefault(k, start + sp.start)
            bscore.setdefault(k, []).append(float(sp.score))
        accept = len(block) if last else len(block) - KEEP_BACK
        for k in range(accept):
            word_start[block[k][0]] = bstart[k] * frame
            word_score.extend(bscore[k])
        if last:
            break
        start = bstart[accept]
        pos += accept
    first = {}
    for wi, (_, a) in enumerate(ref):
        if a not in first and wi in word_start:
            first[a] = word_start[wi]
    ayah_ids = sorted(first)
    rows = []
    for k, a in enumerate(ayah_ids):
        st = first[a]
        e = first[ayah_ids[k + 1]] if k + 1 < len(ayah_ids) else dur
        rows.append([a, int(st * 1000), int(e * 1000)])
    conf = sum(word_score) / max(len(word_score), 1)
    stats = {'surah': surah, 'ayahs': n, 'duration_s': round(dur, 1), 'timed': f'{len([a for a in ayah_ids if a > 0])}/{n}',
             'has_basmala': 0 in first, 'mean_token_conf': round(conf, 3), 'first_rows': rows[:4]}
    return rows, stats


def main():
    base = sys.argv[1].rstrip('/')
    surahs = [int(x) for x in sys.argv[2:]]
    out, stats = {}, []
    with tempfile.TemporaryDirectory() as tmp:
        for s in surahs:
            mp3 = os.path.join(tmp, f'{s:03d}.mp3')
            subprocess.check_call(['curl', '-sSLf', '--retry', '3', '-o', mp3, f'{base}/{s:03d}.mp3'])
            wav = os.path.join(tmp, f'{s:03d}.wav')
            subprocess.check_call(['ffmpeg', '-loglevel', 'error', '-y', '-i', mp3, '-ac', '1', '-ar', '16000', wav])
            rows, st = (align_ctc if os.environ.get('ALIGN_METHOD', 'ctc') == 'ctc' else align)(s, wav)
            out[str(s)] = rows
            stats.append(st)
            print('STATS', json.dumps(st, ensure_ascii=False), flush=True)
    path = os.environ.get('ALIGN_OUT', 'timings.json')
    json.dump(out, open(path, 'w'), separators=(',', ':'))
    print('TIMINGS', json.dumps(out, separators=(',', ':')))


if __name__ == '__main__':
    main()
