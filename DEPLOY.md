# Chạy Rank trên máy này + Cloudflare Tunnel

Không deploy lên server nào. App chạy ngay trên máy này, Cloudflare Tunnel (đã cài thành service) trỏ domain vào `http://localhost:10000`.

```
Internet ─► Cloudflare ─► cloudflared (service trên máy) ─► localhost:10000 ─► container "rank"
                                                                                └─► ~/rank-data/bracket.db (SQLite)
```

| File | Vai trò |
|---|---|
| `Dockerfile` | Build 2 stage: Go build (kèm vet + test) → image distroless chỉ có binary, user nonroot |
| `deploy/docker-compose.yml` | Chạy container `rank`, publish `:10000`, mount thư mục data `~/rank-data` (đổi bằng biến `RANK_DATA_DIR`) |

## Chạy bằng Docker (khuyên dùng)

```bash
docker build -t rank:latest .
docker compose -p rank -f deploy/docker-compose.yml up -d
```

Sửa code xong chạy lại đúng hai lệnh trên. Data nằm ở `~/rank-data` (ngoài container) nên **build lại không mất data**.

Thư mục data phải thuộc uid 65532 (user của container): `sudo chown -R 65532:65532 ~/rank-data`.

## Chạy không Docker

```bash
./run-local.sh        # đọc .env (PORT, DB_PATH), chạy `go run .`, Ctrl+C để dừng
```

Data ở `./data/bracket.db`. Đừng chạy cùng lúc với container (trùng cổng nếu `PORT=10000`).

## Giữ data

- **Không** xóa `~/rank-data` (Docker) hoặc `data/` (không Docker).
- Đừng đổi `RANK_DATA_DIR` / `DB_PATH` giữa các lần chạy, app sẽ tạo DB trống mới.

## Sao lưu / khôi phục

```bash
docker exec rank /bracket backup          # giữ 10 bản trong ~/rank-data/backups
```

Khôi phục một bản:

```bash
docker stop rank
cp ~/rank-data/backups/<file>.db ~/rank-data/bracket.db
rm -f ~/rank-data/bracket.db-wal ~/rank-data/bracket.db-shm
sudo chown 65532:65532 ~/rank-data/bracket.db
docker start rank
```

## Vận hành

```bash
docker logs -f rank
docker ps --filter name=rank
curl -s -o /dev/null -w '%{http_code}\n' http://localhost:10000/api/brackets/doi   # 200 = có data, 404 = chưa có
```

Trang không có mã chỉnh sửa theo IP/LAN: ai có link tunnel đều thao tác được (sửa cần mật khẩu của app). Cần chặn thêm thì dùng Cloudflare Access.
