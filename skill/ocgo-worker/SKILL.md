---
name: ocgo-worker
description: Giao việc cho worker OCGO (DeepSeek qua OpenCode Go) và review kết quả, ở bất kỳ project nào. Dùng khi người dùng bảo "giao cho worker", "để worker làm", "chạy ocgo-worker", khi master cần một tác vụ code/test/commit được làm bởi worker, hoặc khi review/giao lại việc worker đã làm.
---

# Worker OCGO: giao việc, verify, review

Opus (master) chỉ dùng đầu óc: chốt "đạt" là gì, viết brief, chấm chất lượng. Worker (DeepSeek, rẻ) làm, tự verify, nộp bằng chứng. Master không làm thay phần đã giao và **không đọc log dài hay cả file code**.

## Giao hay tự làm (đánh giá trước khi viết brief)

Giao worker không tự rẻ hơn: Opus vẫn trả cho phần đọc, viết brief, review và điều phối. Trả lời 3 câu, câu nào "không" thì **tự làm**:

1. **Brief ngắn hơn hẳn code?** Code dự kiến ≥ ~3 lần brief thì giao. Brief phải dán gần hết lời giải (YAML, chữ ký hàm, markup đầy đủ), hoặc việc chỉ dưới ~200 dòng, thì tự làm.
2. **Worker tự kiểm được là xong?** Có test, lệnh hoặc grep đo được thì giao. "Đúng" phụ thuộc gu hoặc mắt (motion, spacing, cảm giác UI) thì tự làm, hoặc chỉ giao phần khung.
3. **Độc lập với ngữ cảnh session?** Chỉ cần vài file chỉ rõ đường dẫn thì giao. Cần quyết định vừa chốt, nhánh vừa ghép, PR đang mở, hay lỗi vừa thấy trong session thì tự làm.

Thêm: nhiều phần độc lập thì giao song song để lợi thời gian. Mỗi worker `--watch` tốn sự chú ý của người dùng (trust, duyệt lệnh), nên khi họ bận hoặc vắng, việc nhỏ tự làm. Báo ngắn cho người dùng kết luận "giao" hay "tự làm" kèm lý do trước khi bắt đầu.

## 0. Chuẩn bị (một lần mỗi project)

- Có `.ocgo/` thì đọc `config.sh`, `rules.md`. Có `CLAUDE.md` thì đọc phần master/worker (luật dự án thắng luật ở đây).
- Không có `.ocgo/verify.sh` thì `ocgo-verify` dùng mẫu tự nhận diện (`templates/verify-auto.sh`): `git diff --check`, cú pháp shell trong diff, script test/lint/typecheck của Node, ruff/mypy/pytest, cargo test/clippy, go vet/test, swift test. Không tự build Xcode/Gradle.
- Cần hơn thế thì đề xuất tạo `.ocgo/verify.sh` (hỏi người dùng trước): `verify-basic.sh` (danh sách lệnh) hoặc `verify-ui.sh` (dev server + Playwright chụp mọi trạng thái × kích thước màn hình, kiểm console / cuộn ngang / chữ cắt / vùng chạm, ghép `contact.png`; cần `npm i -D playwright`).
- Verify là hợp đồng chung: worker và master chạy cùng một lệnh. Worker không sửa được `.ocgo/` hay mục Kiểm tra.

## 1. Brief (file, rồi `--task-file`)

**Worker là DeepSeek 4.1 flash, cỡ Haiku/Sonnet: làm tốt khi được chỉ đường, dễ lan man hoặc làm quá tay khi phải tự đoán.** Opus quyết hết phần thiết kế, worker chỉ thực thi. Brief cho flash phải:

- **Nhỏ:** một việc chạm khoảng 1–3 file. Việc lớn hơn thì chia thành nhiều brief nối tiếp.
- **Chỉ đúng chỗ:** đường dẫn đầy đủ, tên hàm/component cần sửa; dán chữ ký hàm hoặc đoạn code liên quan để worker không phải đi tìm.
- **Đã chọn cách làm:** chỗ nào có nhiều cách thì Opus chọn sẵn và nói lý do ngắn; không để worker tự cân nhắc kiến trúc.
- **Có mẫu để bắt chước:** chỉ một file/hàm tương tự trong repo ("làm giống `src/x.ts`").
- **Bước đánh số**, mỗi bước có cách tự kiểm nhanh.
- **Danh sách KHÔNG làm:** không refactor, không đổi tên, không thêm thư viện, không sửa file ngoài danh sách, không "cải thiện" thêm, không đổi format/style file khác.
- Mục Kiểm tra luôn có `ocgo-check no-diff-outside <các file được phép>` để chặn làm lan.

Worker không thấy cuộc chat. Phần đáng tiền nhất của Opus là chốt "đạt" trước khi giao.

```
# <tên việc>
## Mục tiêu
## Xong khi        (đo được, bằng lời)
## Tham chiếu      (UI: ảnh/Figma/component mẫu, đường dẫn đầy đủ; trạng thái cần có: rỗng, đang tải, lỗi, dữ liệu dài...)
## Bối cảnh        (file cần đọc; quyết định đã chốt; điều KHÔNG được đổi)
## Giới hạn        (phạm vi file, có push không, có được sửa test không)
## Kiểm tra        (code block, mỗi dòng một lệnh; exit 0 = đạt. ocgo-verify tự chạy, worker không sửa được)
```

Mục `## Kiểm tra` biến "Xong khi" thành lệnh chạy được, cho mọi loại việc:

```
npm test -- src/cart.test.ts                    # code: test đúng phần vừa sửa
grep -q 'export function parseSha' src/rules.ts # code: API đã có
ocgo-check ci-green android.yml                 # GitHub: CI xanh trên đúng commit HEAD
ocgo-check pushed                               # nhánh đã push, trùng HEAD
ocgo-check pr main                              # PR mở vào main, head trùng HEAD
ocgo-check commits-conventional                 # commit đúng quy ước
ocgo-check no-diff-outside 'android/**' 'docs/**'  # không sửa ngoài phạm vi
test "$(gh issue view 12 --json state -q .state)" = CLOSED   # issue
```

Viết ít lệnh nhưng trúng: mỗi lệnh kiểm một điều mà nếu sai thì việc coi như hỏng. Nhận xét khi `--resume` cũng có thể có mục `## Kiểm tra`: lệnh mới được cộng thêm.

Thiếu trạng thái nào trong `STATES` của verify-ui thì ghi vào brief để worker thêm route/demo cho trạng thái đó (worker không sửa được `.ocgo/`; cần đổi `STATES` thì master hỏi người dùng rồi tự sửa).

Một brief = một việc = một nhánh.

### Chia cho nhiều worker (Opus tự đánh giá)

Việc nặng thì Opus quyết có chia hay không; không bắt buộc. Chia khi **cả ba** đúng:
- các phần **không đụng chung file** (kể cả file cấu hình, lockfile, file index/export dùng chung);
- **không phần nào cần kết quả của phần khác** để bắt đầu;
- mỗi phần tự có mục Kiểm tra riêng, kiểm được một mình.

Không chia khi: các phần cùng sửa một file, việc nhỏ (chia tốn công viết brief và review hơn là làm một lần), hoặc dùng chung tài nguyên chỉ có một (điện thoại qua adb, database local, máy đo).

Phần phụ thuộc nhau thì chạy **nối tiếp**: phần sau dùng `--base worker/<phần-trước>` để bắt đầu từ nhánh của phần trước.

Cách chạy song song:
- Tối đa khoảng 3–4 worker một lúc: người dùng phải xem và duyệt lệnh ở từng tab watch.
- Mỗi worker một tab `run_in_terminal`, `--name` khác nhau; mỗi worker tự có worktree và nhánh riêng.
- Một Monitor chờ tất cả: lặp qua các thư mục run, in ra mỗi khi một run được Stop hook cho dừng (dòng cuối `gate.log` là `cho dừng`) hoặc có `DONE` (xem mục 3; không dùng dòng `status:`).
- Review từng run như bình thường. Đạt hết thì đề xuất người dùng thứ tự merge (worker không được merge). Sau khi người dùng merge, chạy `ocgo-verify --dir <repo>` trên nhánh đã ghép để chắc các phần không phá nhau.

## 2. Chạy

- **Luôn `--watch` (mặc định)**, không `--headless` trừ khi người dùng nói rõ.
- `run_in_terminal` (không dùng Bash), rồi `show_pane` terminal đúng tab:
  `ocgo-worker --name <tên> [--branch feat/x] [--base main] --task-file <brief.md>`
- Nhánh nền: `git fetch` ngay trước khi chạy, rồi truyền `--base origin/<nhánh>`. Ref local có thể đã cũ (ví dụ sau khi một PR merge trên GitHub), và worker sẽ bắt đầu từ commit cũ. Lưu ý: `--base origin/<nhánh>` làm nhánh worker *theo dõi* nhánh nền, nên `git push` trần có thể đẩy vào nhánh nền (luật chặn chỉ chặn main/master). Brief phải ghi lệnh push tường minh `git push -u origin HEAD:<nhánh-worker>` ở lần push đầu.
- Repo mới: lần đầu Claude Code hỏi trust thư mục; nhắc người dùng chọn Yes (master không bấm thay).
- Mặc định flash. Chỉ lên model mạnh hơn (`--list-models`, `--model`) khi flash đã fail ở việc này.

## 3. Chờ

Không poll bằng sleep. Monitor tới khi **Stop hook đã cho worker dừng** (dòng cuối `gate.log` bắt đầu bằng `cho dừng`) hoặc tiến trình đã thoát (`DONE`):
`until tail -n1 <run>/gate.log 2>/dev/null | grep -q ' cho dừng' || test -f <run>/DONE; do sleep 3; done`

**Không dùng dòng `status:` trong `result.md` làm tín hiệu xong.** Worker hay ghi `status: done` *trước* khi verify; Stop hook chặn lại và worker còn chạy tiếp (sửa, `npm ci`, verify lại, có khi hạ thành `partial`). Review lúc đó là review bản dở. Ở `--watch`, TUI vẫn mở sau khi xong nên `DONE` chỉ có khi người dùng thoát; cũng đừng chờ PID thoát.

Trước khi review, kiểm lại: dòng cuối `gate.log` là `cho dừng`, và đọc `status:` *lúc đó* (có thể đã đổi). Bị chặn rồi worker làm tiếp thì dòng mới trong `gate.log` sẽ là `chặn N/3`: chờ tiếp.

Worker không thể ghi `status: done` khi chưa verify PASS: Stop hook chặn và bắt sửa, tối đa 3 lần rồi tự hạ thành `partial`.

## 4. Review theo tầng, rẻ trước đắt sau

1. `ocgo-worker --review <run>` (Bash). Một lệnh, output gọn:
   - status worker tự báo, số vòng sửa, số lần hook chặn;
   - **verify do master chạy lại độc lập** (verify project + mục Kiểm tra); log đầy đủ ở file, chỉ đọc khi FAIL;
   - **đối chiếu lời khai**: commit có thật và là HEAD, nhánh đúng, đã push khớp origin, run CI đúng SHA và success, PR đúng nhánh và head;
   - **đường tắt / rủi ro**: .skip/.only, tắt kiểm tra kiểu/lint, `any`, catch rỗng, TODO, log gỡ lỗi, chữ giống key, xoá test/assert, đổi code mà không đổi test, đụng CI/cấu hình kiểm, lockfile đổi lạ, file nhị phân; kèm `file:dòng`.
   - Có FAIL, hoặc WARN đụng test/CI/đường tắt mà brief không cho → rework luôn, chưa cần nhìn tiếp.
2. Diff: chỉ mở đúng `file:dòng` mà bước 1 chỉ ra, hoặc file lõi của việc (`git -C <worktree> diff <base> -- <file>`). Không đọc cả diff lớn. Logic không có test nào bắt được thì Opus tự đọc đúng phần đó.
3. UI: xem **một** ảnh `contact.png` (Read). Chỉ mở ảnh lẻ hoặc browser pane ở chỗ nghi ngờ; cần thử dữ liệu xấu thì dùng skill `break-ui`.
4. Kết luận và ghi lại:
   - **Đạt**: `ocgo-worker --verdict <run> pass "lý do ngắn"`, báo người dùng nhánh + bằng chứng, đề xuất merge (người dùng quyết).
   - **Chưa đạt**: `--verdict <run> rework "..."`, rồi giao lại trên đúng phiên: `ocgo-worker --resume <run> --task-file <nhận-xét.md>` (chạy bằng `run_in_terminal`). Nhận xét chỉ rõ ảnh nào / file nào, sai gì, kỳ vọng gì.
   - **Quá 2 vòng sửa** hoặc việc nặng về gu: `--verdict <run> takeover "..."`; master tự làm phần đó hoặc viết lại brief. Không để vòng lặp đốt token.
   - Blocked / cần quyết định: hỏi người dùng.

`~/.local/state/ocgo/reviews.tsv` gom mọi verdict: thỉnh thoảng đọc để biết loại việc nào worker làm tốt, loại nào nên tự làm.

## 5. Dọn

Sau khi người dùng merge: `git -C <repo> worktree remove <worktree>`, xoá nhánh `worker/...` nếu không dùng. Hỏi trước khi xoá.

## Luật cứng (script đã chặn, brief vẫn nhắc)

Không push main/master, không force-push, không tag/release, không merge, không đổi remote/config, không sửa `.ocgo/`. Key ở `~/.config/ocgo/key`: không đọc, in hay commit.
