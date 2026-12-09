# Deploy lên server LAN bằng Docker + GitHub Actions (self-hosted runner)

Làm giống project CV: **self-hosted runner** trên server tự kết nối ra GitHub lấy job, build image và chạy container ngay tại chỗ. Không cần mở cổng, không cần registry.

```
Nginx (cổng 80, khi có domain)
  └─► 127.0.0.1:8081 ─► container "rank" (image rank:<commit>, mở :8081 trong LAN)
                           └─► volume rank-data: /data/bracket.db (SQLite)
                                                 /data/backups/ (10 bản gần nhất)
```

CV đã dùng cổng 8080 nên Rank dùng **8081**.

| File | Vai trò |
|---|---|
| `Dockerfile` | Build 2 stage: Go build (kèm vet + test) → image distroless chỉ có binary, user nonroot |
| `deploy/docker-compose.yml` | Chạy container `rank`, publish `:8081`, gắn volume `rank-data` |
| `deploy/nginx-rank.conf` | Site Nginx cho domain riêng (khi có) |
| `.github/workflows/deploy.yml` | Build → sao lưu SQLite → `compose up` → health check → rollback nếu lỗi |

## 1. Repo: nên để private

Repo đang **public**. Workflow chỉ chạy khi push `main` hoặc bấm tay (không chạy theo PR), nên người ngoài không chạy được code trên server qua PR. GitHub vẫn khuyên **không dùng self-hosted runner với repo public**: nếu sau này có ai thêm workflow chạy theo `pull_request`, server sẽ bị lộ. Đổi private: repo → Settings → General → Danger Zone → Change visibility.

## 2. Không có mã chỉnh sửa, không cần secret

Trang không có mã chỉnh sửa: **ai mở được trang cũng sửa được kết quả**. Server chỉ chạy trong LAN nên phạm vi là người trong mạng nội bộ. Nếu sau này mở ra internet thì nên thêm lại lớp bảo vệ (mã chỉnh sửa, hoặc Basic Auth ở Nginx).

Workflow không đọc secret nào. Environment `ENV_FILE` tạo trước đây có thể xóa (Settings → Environments).

## 3. Cài runner cho repo Rank (một lần)

Runner của CV gắn với repo CV, không lấy job của repo Rank. Cài thêm một runner nữa trên cùng server, cùng user `deploy` (đã thuộc group docker từ khi cài CV):

1. GitHub repo Rank → **Settings → Actions → Runners → New self-hosted runner** → **Linux**, đúng kiến trúc.
2. Chạy các lệnh GitHub hiện ra **bằng user deploy**, trong **thư mục riêng**:

```bash
sudo -iu deploy
mkdir actions-runner-rank && cd actions-runner-rank
curl -o runner.tar.gz -L <link trên trang GitHub>
tar xzf runner.tar.gz
./config.sh --url https://github.com/thangdangsad/Rank --token <token trên trang GitHub> --name rank-lan
exit
```

3. Cài thành service (user admin có sudo):

```bash
sudo bash -c 'cd /home/deploy/actions-runner-rank && ./svc.sh install deploy && ./svc.sh start && ./svc.sh status'
```

Kiểm tra: trang **Runners** của repo Rank hiện **Idle**.

## 4. Deploy

Push lên `main` (hoặc **Actions → deploy → Run workflow**). Workflow chạy trên server:

1. `docker build` (trong đó chạy `go vet` + `go test`; test fail → không có image)
2. Sao lưu SQLite của container đang chạy (`/bracket backup`, giữ 10 bản trong volume)
3. `docker compose up -d` với tag `rank:<commit>`
4. Health check `GET /api/brackets/doi` (200 hoặc 404 là OK); lỗi thì chạy lại tag trước đó
5. Xóa image cũ, giữ 5 bản gần nhất

Mở `http://192.168.1.117:8081/`.

## Khi có domain public

1. Trỏ DNS `A` về IP public, mở cổng 80/443 vào server.
2. Sửa `server_name` trong `deploy/nginx-rank.conf`, chép vào `/etc/nginx/sites-available/rank`:

```bash
sudo ln -sf /etc/nginx/sites-available/rank /etc/nginx/sites-enabled/rank
sudo nginx -t && sudo systemctl reload nginx
sudo certbot --nginx -d rank.domain.com
```

Cổng 80 theo IP đã thuộc site CV, nên Rank cần domain riêng để đi qua Nginx.

## Vận hành

```bash
docker logs -f rank                                  # log
docker ps --filter name=rank                         # trạng thái + (healthy)
docker inspect rank --format '{{.Config.Image}}'     # commit đang chạy
docker exec rank /bracket backup                     # sao lưu tay
```

Chép bản sao lưu ra ngoài server (container không có shell, dùng `docker cp`):

```bash
docker exec rank /bracket backup
docker cp rank:/data/backups ./rank-backups
```

Khôi phục một bản sao lưu:

```bash
docker stop rank
docker run --rm -v rank-data:/data -v "$PWD/rank-backups:/b:ro" alpine \
  sh -c 'cp /b/<file>.db /data/bracket.db && rm -f /data/bracket.db-wal /data/bracket.db-shm && chown 65532:65532 /data/bracket.db'
docker start rank
```

Rollback về commit cũ: **Actions → deploy → Run workflow** trên commit đó (hoặc revert rồi push). Workflow tự rollback khi health check lỗi.

## Cloudflare Tunnel (public qua domain Cloudflare)

Container `rank-cloudflared` (profile `tunnel`) tự kết nối ra Cloudflare, không cần mở cổng/Nginx.

1. Cloudflare Zero Trust → **Networks → Tunnels → Create tunnel** (Cloudflared) → copy **token**.
2. Tab **Public Hostname**: hostname `rank.domain.com`, Service `HTTP` → `rank:8080` (cùng network compose).
3. GitHub repo → **Settings → Secrets and variables → Actions → New repository secret**: `CLOUDFLARE_TUNNEL_TOKEN` = token.
4. Push `cloudflare` hoặc `main` (hoặc chạy tay workflow) → tunnel được bật cùng lúc deploy.

Chưa có secret thì workflow chỉ deploy app như cũ. Vì mở ra internet, nên bảo vệ trang bằng **Cloudflare Access** (Zero Trust → Access → Applications) vì app không có mã chỉnh sửa.

## Chạy local + sửa code, build lại không mất data

Dữ liệu nằm ở **file SQLite**, tách khỏi code/binary, nên sửa code rồi chạy lại không ảnh hưởng data.

**Chạy local** (data ở `./data/bracket.db`, cấu hình trong `.env`):

```bash
./run-local.sh                 # chạy app + gắn Cloudflare Tunnel; Ctrl+C để dừng
# sửa code xong: Ctrl+C rồi chạy lại ./run-local.sh (go run tự build lại)
```

Chỉ build binary: `go build -o bracket .` rồi `DB_PATH=./data/bracket.db ./bracket`.

**Chạy Docker** (data ở volume `rank-data`):

```bash
docker build -t rank:latest .
docker compose -p rank -f deploy/docker-compose.yml up -d     # tạo lại container, volume giữ nguyên
```

Quy tắc giữ data:

- **Không** xóa `data/` (local) hoặc volume `rank-data` (Docker).
- **Không** dùng `docker compose down -v` hoặc `docker volume rm rank-data` (`-v` xóa volume). `down` thường thì an toàn.
- Đừng đổi `DB_PATH` giữa các lần chạy, nếu không app sẽ tạo DB trống mới.

Sao lưu trước khi sửa lớn:

```bash
cp data/bracket.db data/bracket.$(date +%F-%H%M).db.bak      # local (dừng app trước cho chắc)
docker exec rank /bracket backup                              # Docker, giữ 10 bản trong volume
```
