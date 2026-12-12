#!/usr/bin/env bash
# Self-contained generator for the original 16-core, tile-2x2 project.
# Usage: bash create_matmul8x8_16core_tile2x2.sh [new_directory]
# Preserves all 13 original files byte-for-byte. Does not compile or simulate.
set -euo pipefail
set -o noclobber

if (( $# > 1 )); then
    printf 'Usage: bash %s [new_directory]\n' "$0" >&2
    exit 2
fi

destination="${1:-./matmul8x8_16core_tile2x2_15dsp_1logic}"
if ! mkdir -- "$destination"; then
    printf 'Cannot create destination: %s (parent must exist; destination must not exist).\n' "$destination" >&2
    exit 1
fi

mkdir -- "$destination/quartus"
mkdir -- "$destination/rtl"
mkdir -- "$destination/tb"

cat > "$destination/README.txt" <<'__MATMUL16_FILE_00__'
MATMUL 8x8 - TILE 2x2 - LƯỚI 4x4 CORE - 15 DSP + 1 LOGIC
Ngày: 2026-11-13

1. Cấu hình và phạm vi

Phiên bản riêng dựa trên baseline matmul8x8_4core_tile4x4. Baseline cũ được giữ nguyên.
Tính toàn bộ C[8x8] = A[8x8] * B[8x8], mặc định A/B signed16, C signed35.
C chia thành 16 tile 2x2. Mỗi tile C có một core vật lý, một bộ nhân dùng chung
cho bốn phần tử C và một RAM giữ bốn partial sum. A/B đều được lưu theo tile 2x2.

Core00 ... Core32: multstyle="dsp" (15 core).
Core33, GID=15:     multstyle="logic" (1 core).
Chỉ thay kiểu ánh xạ bộ nhân; cả hai nhánh có cùng pipeline và giao thức.
Bộ nhân logic là phép nhân signed tổ hợp trong logic FPGA, chốt kết quả mỗi
clock như nhánh DSP; không phải bộ nhân tuần tự dịch-cộng nhiều clock.
Tên 15 DSP + 1 logic thể hiện cấu hình RTL. Cần báo cáo Quartus xác nhận
số bộ nhân phần cứng, LE/LAB, M9K và timing thực tế. Chưa chạy Quartus ở đây.

2. Các file

  rtl/matmul8x8_top.sv       : hai BRAM A/B, cổng nạp tile, cờ loaded và dataflow.
  rtl/matmul8x8_dataflow.sv  : chọn tile, mesh 4x4, bốn lượt K, xuất 64 kết quả.
  rtl/tile_c2x2_1mul.sv      : một core 2x2; bộ nhân chọn DSP hoặc logic.
  rtl/tile_bram.sv          : 16 word x (4*ELEM_W) bit, đọc đồng bộ.
  tb/tb_matmul8x8_top.sv     : kiểm tra full matrix, từng phép nhân/ghi C và protocol.
  run_sim.ps1 / run_sim.sh  : chạy Icarus Verilog.
  test-results-16bit.txt    : kết quả mô phỏng signed16.
  test-results-8bit.txt     : kiểm tra bổ sung signed8.
  quartus/*.qpf/.qsf/.sdc   : project đánh giá accelerator, dùng virtual pin.

Top-level entity: matmul8x8_top. Chỉ thêm BỐN file RTL trong gói này.
Không thêm các module cùng tên từ bản tile4x4 hoặc các phiên bản cũ.

3. Giao diện đổi so với baseline tile4x4

                         Cũ                         Mới
  Tile                   4x4                        2x2
  Lưới core              2x2                        4x4
  Bộ nhân                4 DSP-preferred            15 DSP-preferred + 1 logic
  load_tile_id           [1:0], 0..3                [3:0], 0..15
  load_tile_data         256 bit                    64 bit (signed16)
  Số tile mỗi A/B        4                          16
  Số lượt K              2                          4
  RAM C mỗi core         16 word x35                4 word x35
  result_addr/data       6 bit / signed35           giữ nguyên

4. Đóng gói và nạp tile

tile_id = 4*tile_row + tile_column, tile_row/column đều từ 0..3.
Trong ma trận 8x8, tile(R,S) chứa hàng 2R..2R+1, cột 2S..2S+1.
ID0 chứa hàng/cột 0..1; ID15 chứa hàng/cột 6..7.

Tile cục bộ:  x00 x01
              x10 x11
load_tile_data = {x11, x10, x01, x00}; x00 ở các bit thấp.
load_tile_data[(2*r+c)*ELEM_W +: ELEM_W] = tile[r][c].

load_matrix=0: A; load_matrix=1: B.
Tile được nhận tại cạnh lên khi load_valid && load_ready.
Nạp đủ 16 tile A và 16 tile B trước khi start. Có thể nạp khác thứ tự,
ghi lại tile, hoặc chỉ cập nhật một tile khi idle. loaded_a/b có 16 bit.
Ghi input có ưu tiên hơn start nếu cả hai được yêu cầu cùng clock.
start chỉ được nhận tại cạnh lên khi start && start_ready.
Hạ start sau khi nhận để không tự khởi động lại khi hệ thống trở về idle.
Không cho ghi input khi đang tính hoặc đang xuất kết quả.

5. Dataflow giữ nguyên nguyên lý systolic theo tile

             B0          B1          B2          B3
              v           v           v           v
 A0 ------> [00 DSP] --> [01 DSP] --> [02 DSP] --> [03 DSP]
              v           v           v           v
 A1 ------> [10 DSP] --> [11 DSP] --> [12 DSP] --> [13 DSP]
              v           v           v           v
 A2 ------> [20 DSP] --> [21 DSP] --> [22 DSP] --> [23 DSP]
              v           v           v           v
 A3 ------> [30 DSP] --> [31 DSP] --> [32 DSP] --> [33 LOGIC]

Mũi tên ngang mang A, mũi tên dọc mang B. Không chuyển partial sum giữa core.
K là chỉ số tile theo chiều cộng dồn, K=0,1,2,3.

  K=0: C(R,S)  = A(R,0) * B(0,S)
  K=1: C(R,S) += A(R,1) * B(1,S)
  K=2: C(R,S) += A(R,2) * B(2,S)
  K=3: C(R,S) += A(R,3) * B(3,S)

Mỗi lượt, đọc A(slot,K) và B(K,slot) cùng lúc, slot=0..3.
Địa chỉ A={fetch_slot,k_block}; địa chỉ B={k_block,fetch_slot} (mỗi field 2 bit).
Mỗi tile A/B được đọc BRAM đúng một lần trong cả phép nhân: 16+16=32 word,
32*4=128 phần tử. Đây là truy cập input BRAM, không phải tổng mọi di chuyển nội bộ.

Phát tile tại đầu hàng r và cột c lần lượt ở t=r và t=c.
Core(r,c) nhận hai tile đúng tại t=r+c. Ma trận offset theo clock:
  0 1 2 3
  1 2 3 4
  2 3 4 5
  3 4 5 6
Tile chốt ở mỗi core rồi forward một hop/clock từ chính buffer A/B dùng để tính.
Core không chờ tính xong mới forward. Không có backpressure độc lập trên các link;
engine bảo đảm mọi core sẵn sàng và không phát lượt K mới trước khi tất cả xong.
done_mask rộng 16 bit ghi nhớ các xung done lệch nhau. Không AND tức thời các xung.
Không prefetch lượt K sau khi lượt hiện tại đang tính; đây vẫn là lịch baseline.

6. Core và partial sum

Một lượt core phát 8 tích theo issue_index={k,row,column}, mỗi field 1 bit:
  k=0: dest=0,1,2,3; k=1: dest=0,1,2,3.
Stage 1 chốt product và đọc C; stage 2 cộng/ghi C, một tích mới mỗi clock.
Tại lượt K=0, k cục bộ=0 ghi đè cả bốn vị trí; các bước sau cộng tiếp.
RAM C không reset toàn bộ; reset chỉ vô hiệu trạng thái/valid.
Mỗi core có 32 phép nhân và 32 lần ghi C trong toàn phép nhân 8x8.
Tổng 16 core: 512 tích, 512 lần ghi C. Cổng đọc/ghi C không đụng cùng địa chỉ.
ACC_W=35 đủ cho tám tích signed16; không có saturation hoặc cắt về 16 bit.

7. Đầu ra và reset

result_addr=8*row+column, thứ tự 0..63 theo hàng toàn ma trận, không theo từng tile.
Core chứa phần tử = {addr[5:4],addr[2:1]}; địa chỉ nội bộ = {addr[3],addr[0]}.
Mỗi cạnh result_valid && result_ready chuyển một phần tử C.
Nếu result_ready=0, giữ nguyên valid/address/data và không đọc trước phần tử mới.
done là xung một clock sau cạnh nhận phần tử cuối; busy bao gồm cả xuất kết quả.
Một lần start hoàn thành cả 64 giá trị C, không cần người dùng điều khiển bốn lượt K.

rst là reset đồng bộ, active high. Reset giữa chừng hủy tác vụ hiện tại,
xóa các loaded-mask; phải nạp lại đủ A/B. RAM vật lý không bị xóa.
Không cần reset giữa các phép nhân bình thường; có thể tái sử dụng A/B.

8. Mô phỏng và latency đã kiểm tra

Chạy từ thư mục gói:
  PowerShell: ./run_sim.ps1
              ./run_sim.ps1 -DataWidth 8
              ./run_sim.ps1 -Wave
  Linux:      bash run_sim.sh 16
              bash run_sim.sh 8
Cần Icarus Verilog có SystemVerilog (-g2012). PowerShell hỗ trợ -Iverilog/-Vvp
để chỉ định executable. -Wave ghi build/matmul8x8_top.vcd.
Nhịp 10 ns trong testbench chỉ phục vụ mô phỏng chức năng, không chứng minh Fmax.

Đã PASS 157 phép nhân full 8x8 cho mỗi ELEM_W=16 và ELEM_W=8:
- 1 ca nạp thiếu tile 15, thứ tự không tuần tự và nạp lặp.
- 8 ca directed: zero, trái/phải identity, hàng/cột phân biệt, signed min/max.
- 8 ca chỉ bật một k toàn cục để kiểm tra đủ bốn lượt K.
- 100 ca random, có/không backpressure.
- 4 ca tái sử dụng A/B, không reset.
- 4 ca reset lúc fetch/forward/compute/output rồi nạp lại và chạy.
- 32 ca cập nhật riêng từng tile của cả A và B.
Kiểm tra từng toán hạng, từng lần ghi partial sum, mọi tile tại từng hop,
offset r+c, 4 packet/4 done/core, 32 tích/core, 4 C read/core, không collision.
Kiểm tra stall dài ở phần tử đầu/cuối, không nhận load/start lúc busy.
Testbench xác nhận đúng 15 nhánh DSP và một nhánh logic trong RTL được elaboration;
đây không phải xác nhận số DSP vật lý sau synthesis.

Với BRAM đồng bộ một clock và result_ready luôn bằng 1, chưa tính nạp A/B:
  Cạnh nhận start             = 0
  Kết quả đầu tiên hợp lệ     = 101
  Nhận kết quả cuối / done    = 165
  Mỗi core: 8 issue + 1 drain = 9 clock từ nhận tile tới done
  Mỗi lượt toàn mạng          = 25 clock; 4 lượt = 100 clock
  Đọc C đầu                  = 1 clock; xuất C = 64 clock
  16 bộ nhân cùng issue       = 2 clock/lượt, tổng 8 clock/tác vụ

Baseline tile4x4 có 211 clock trong cùng điều kiện; bản này là 165 clock,
không phải nhanh gấp bốn dù số bộ nhân tăng bốn lần. Nạp 32 word thay vì 8,
skew 6 clock và bốn lần fetch/barrier làm giảm mức tận dụng. Thời gian thực
còn phụ thuộc Fmax và tốc độ nạp/nhận của hệ thống bên ngoài.

9. Quartus và giới hạn kiểm chứng phần cứng

Mở quartus/matmul8x8_tile2x2.qpf, hoặc từ thư mục quartus chạy:
  quartus_sh --flow compile matmul8x8_tile2x2

Project nhắm EP4CE6E22C8, bật nhận diện RAM nhỏ, chỉ thêm bốn file RTL.
Các cổng dữ liệu/điều khiển dùng virtual pin để đánh giá tài nguyên khối tính;
clk vẫn là chân thật nhưng chưa gán chân board. Đây không phải project để
nạp trực tiếp lên board. Khi tích hợp board, dùng wrapper giao tiếp và pinout
thực, bỏ virtual pin tương ứng và thay timing I/O.
SDC đặt mục tiêu ví dụ 50 MHz, không phải Fmax đã đo hoặc bảo đảm đạt.

Ước lượng cấu trúc (KHÔNG phải báo cáo Fitter): RAM A/B 64-bit cần khoảng
hai M9K mỗi bên; 16 RAM C 35-bit cần khoảng 16 M9K; tổng khoảng 20 M9K.
Buffer A/B của core: 16*2*64=2048 bit; buffer mép: 8*64=512 bit.
Phải tính thêm bộ nhân logic, 16 bộ cộng, pipeline, mux và FSM khi xét LAB.
Giữ C trong M9K giúp tránh quay lại 64 thanh ghi accumulator có mux ghi/đọc lớn,
nhưng không bảo đảm vừa EP4CE6 hay đạt timing. Chưa có Quartus ở môi trường này.
Sau compile, xem Resource Utilization by Entity, RAM Summary, Embedded
Multiplier usage và TimeQuest setup/hold. Không suy số LAB từ bit thanh ghi.

Tài liệu thuộc tính và virtual pin:
https://docs.altera.com/r/docs/683283/18.1/quartus-prime-standard-edition-user-guide/multiplier-style-for-inferred-multipliers
https://docs.altera.com/r/docs/683283/18.1/intel-quartus-prime-standard-edition-user-guide-design-compilation/assign-virtual-pins
__MATMUL16_FILE_00__

cat > "$destination/run_sim.ps1" <<'__MATMUL16_FILE_01__'
param(
    [string]$Iverilog = '',
    [string]$Vvp = '',
    [ValidateSet(8,16)][int]$DataWidth = 16,
    [switch]$Wave
)
$ErrorActionPreference = 'Stop'
Push-Location $PSScriptRoot
try {
    if (-not $Iverilog) {
        $installedCompiler = Get-Command iverilog -ErrorAction SilentlyContinue
        if ($installedCompiler) { $Iverilog = $installedCompiler.Source }
        else {
            $candidates = @(
                (Join-Path ([System.IO.Path]::GetTempPath()) 'codex-iverilog14-01a18841/bin/iverilog.exe'),
                (Join-Path $PSScriptRoot '../../work/tools/iverilog-14/portable/bin/iverilog.exe')
            )
            foreach ($candidate in $candidates) {
                if (Test-Path -LiteralPath $candidate) {
                    $Iverilog = (Resolve-Path -LiteralPath $candidate).Path
                    break
                }
            }
        }
    }
    if (-not $Iverilog) { throw 'Icarus Verilog not found. Pass -Iverilog and -Vvp or add them to PATH.' }
    $compilerLocation = (Get-Command $Iverilog -ErrorAction Stop).Source
    if (-not $Vvp) {
        $runtimeName = if ($compilerLocation.EndsWith('.exe')) { 'vvp.exe' } else { 'vvp' }
        $Vvp = Join-Path (Split-Path $compilerLocation -Parent) $runtimeName
    }
    New-Item -ItemType Directory -Path build -Force | Out-Null
    $simFile = "build/matmul8x8_top_dw$DataWidth.vvp"
    $compilerArgs = @('-g2012', '-Wall', '-s', 'tb_matmul8x8_top',
        "-Ptb_matmul8x8_top.ELEM_W=$DataWidth", '-o', $simFile,
        'rtl/tile_bram.sv', 'rtl/tile_c2x2_1mul.sv',
        'rtl/matmul8x8_dataflow.sv', 'rtl/matmul8x8_top.sv', 'tb/tb_matmul8x8_top.sv')
    $ivlDir = Join-Path (Split-Path (Split-Path $compilerLocation -Parent) -Parent) 'lib/ivl'
    if (Test-Path -LiteralPath (Join-Path $ivlDir 'ivl.exe')) {
        $ivlPrefix = Resolve-Path -LiteralPath $ivlDir -Relative
        $compilerArgs = @('-B', $ivlPrefix) + $compilerArgs
    }
    & $Iverilog @compilerArgs
    if ($LASTEXITCODE -ne 0) { throw 'SystemVerilog compilation failed.' }
    $simArgs = @($simFile)
    if ($Wave) { $simArgs += '+vcd' }
    & $Vvp @simArgs | Tee-Object -FilePath "test-results-$($DataWidth)bit.txt"
    if ($LASTEXITCODE -ne 0) { throw 'Simulation failed.' }
} finally { Pop-Location }
__MATMUL16_FILE_01__

cat > "$destination/run_sim.sh" <<'__MATMUL16_FILE_02__'
#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
width="${1:-16}"
case "$width" in 8|16) ;; *) echo 'Usage: bash run_sim.sh [8|16]' >&2; exit 2 ;; esac
mkdir -p build
iverilog -g2012 -Wall -s tb_matmul8x8_top \
    "-Ptb_matmul8x8_top.ELEM_W=$width" -o "build/matmul8x8_top_dw$width.vvp" \
    rtl/tile_bram.sv rtl/tile_c2x2_1mul.sv rtl/matmul8x8_dataflow.sv \
    rtl/matmul8x8_top.sv tb/tb_matmul8x8_top.sv
vvp "build/matmul8x8_top_dw$width.vvp" | tee "test-results-${width}bit.txt"
__MATMUL16_FILE_02__

# Preserve the original line endings of test-results-16bit.txt.
base64 --decode > "$destination/test-results-16bit.txt" <<'__MATMUL16_FILE_03__'
UEFTUyBzYW1wbGVfMCBmaXJzdF92YWxpZD0xMDEgZG9uZV9jeWNsZXM9MTY1IGlucHV0X3RpbGVf
cmVhZHM9MzINClBBU1Mgc2FtcGxlXzEgZmlyc3RfdmFsaWQ9MTAxIGRvbmVfY3ljbGVzPTE2NSBp
bnB1dF90aWxlX3JlYWRzPTMyDQpQQVNTIHNhbXBsZV8yIGZpcnN0X3ZhbGlkPTEwMSBkb25lX2N5
Y2xlcz0yMTMgaW5wdXRfdGlsZV9yZWFkcz0zMg0KUEFTUyBzYW1wbGVfMyBmaXJzdF92YWxpZD0x
MDEgZG9uZV9jeWNsZXM9MTY1IGlucHV0X3RpbGVfcmVhZHM9MzINClBBU1Mgc2FtcGxlXzQgZmly
c3RfdmFsaWQ9MTAxIGRvbmVfY3ljbGVzPTIxMyBpbnB1dF90aWxlX3JlYWRzPTMyDQpQQVNTIHNh
bXBsZV81IGZpcnN0X3ZhbGlkPTEwMSBkb25lX2N5Y2xlcz0xNjUgaW5wdXRfdGlsZV9yZWFkcz0z
Mg0KUEFTUyBzYW1wbGVfNiBmaXJzdF92YWxpZD0xMDEgZG9uZV9jeWNsZXM9MjEzIGlucHV0X3Rp
bGVfcmVhZHM9MzINClBBU1Mgc2FtcGxlXzcgZmlyc3RfdmFsaWQ9MTAxIGRvbmVfY3ljbGVzPTE2
NSBpbnB1dF90aWxlX3JlYWRzPTMyDQpQQVNTIHNhbXBsZV84IGZpcnN0X3ZhbGlkPTEwMSBkb25l
X2N5Y2xlcz0yMTMgaW5wdXRfdGlsZV9yZWFkcz0zMg0KQUxMIFBBU1M6IDE1NyBmdWxsIDh4OCBt
YXRyaXggcHJvZHVjdHMsIEVMRU1fVz0xNiBBQ0NfVz0zNQ0KREFUQUZMT1cgUEFTUzogMTYgQSAr
IDE2IEIgdGlsZSByZWFkcyAoMTI4IHNjYWxhcnMpOyBmb3VyIHdhdmVzL2NvcmU7IHN0YXJ0IG9m
ZnNldD1yb3crY29sdW1uICgwLi42KTsgNTEyIHByb2R1Y3RzIGFuZCBldmVyeSBwYXJ0aWFsLXN1
bSB3cml0ZSBjaGVja2VkDQpQQVJBTExFTCBQQVNTOiAxNiBtdWx0aXBsaWVycyBhY3RpdmUgdG9n
ZXRoZXIgZm9yIDggY2xvY2tzL3J1bjsgMTUgRFNQICsgMSBsb2dpYyBSVEwgYnJhbmNoZXM7IHN0
YWdnZXJlZCBkb25lIHB1bHNlcyBjb2xsZWN0ZWQ7IDQgQyByZWFkcy9jb3JlOyBubyBDIFJBTSBj
b2xsaXNpb25zDQpQUk9UT0NPTCBQQVNTOiBtaXNzaW5nIHRpbGUgMTUgLyBhcmJpdHJhcnkgbG9h
ZCBvcmRlciAvIHJlcGVhdGVkIHdyaXRlczsgd3JpdGUvc3RhcnQgcHJpb3JpdHk7IGJ1c3kgbG9h
ZC9zdGFydCByZWplY3Rpb247IHBlcmlvZGljIGFuZCBsb25nIGZpcnN0L2xhc3Qtb3V0cHV0IHN0
YWxsczsgcmV1c2U7IGFsbCAzMiBpbmRpdmlkdWFsIHRpbGUgdXBkYXRlczsgcmVzZXQgZHVyaW5n
IGZldGNoL2ZvcndhcmQvY29tcHV0ZS9vdXRwdXQNCnRiL3RiX21hdG11bDh4OF90b3Auc3Y6Mjcx
OiAkZmluaXNoIGNhbGxlZCBhdCAzODM1MTYwMDAgKDFwcykNCg==
__MATMUL16_FILE_03__

# Preserve the original line endings of test-results-8bit.txt.
base64 --decode > "$destination/test-results-8bit.txt" <<'__MATMUL16_FILE_04__'
UEFTUyBzYW1wbGVfMCBmaXJzdF92YWxpZD0xMDEgZG9uZV9jeWNsZXM9MTY1IGlucHV0X3RpbGVf
cmVhZHM9MzINClBBU1Mgc2FtcGxlXzEgZmlyc3RfdmFsaWQ9MTAxIGRvbmVfY3ljbGVzPTE2NSBp
bnB1dF90aWxlX3JlYWRzPTMyDQpQQVNTIHNhbXBsZV8yIGZpcnN0X3ZhbGlkPTEwMSBkb25lX2N5
Y2xlcz0yMTMgaW5wdXRfdGlsZV9yZWFkcz0zMg0KUEFTUyBzYW1wbGVfMyBmaXJzdF92YWxpZD0x
MDEgZG9uZV9jeWNsZXM9MTY1IGlucHV0X3RpbGVfcmVhZHM9MzINClBBU1Mgc2FtcGxlXzQgZmly
c3RfdmFsaWQ9MTAxIGRvbmVfY3ljbGVzPTIxMyBpbnB1dF90aWxlX3JlYWRzPTMyDQpQQVNTIHNh
bXBsZV81IGZpcnN0X3ZhbGlkPTEwMSBkb25lX2N5Y2xlcz0xNjUgaW5wdXRfdGlsZV9yZWFkcz0z
Mg0KUEFTUyBzYW1wbGVfNiBmaXJzdF92YWxpZD0xMDEgZG9uZV9jeWNsZXM9MjEzIGlucHV0X3Rp
bGVfcmVhZHM9MzINClBBU1Mgc2FtcGxlXzcgZmlyc3RfdmFsaWQ9MTAxIGRvbmVfY3ljbGVzPTE2
NSBpbnB1dF90aWxlX3JlYWRzPTMyDQpQQVNTIHNhbXBsZV84IGZpcnN0X3ZhbGlkPTEwMSBkb25l
X2N5Y2xlcz0yMTMgaW5wdXRfdGlsZV9yZWFkcz0zMg0KQUxMIFBBU1M6IDE1NyBmdWxsIDh4OCBt
YXRyaXggcHJvZHVjdHMsIEVMRU1fVz04IEFDQ19XPTE5DQpEQVRBRkxPVyBQQVNTOiAxNiBBICsg
MTYgQiB0aWxlIHJlYWRzICgxMjggc2NhbGFycyk7IGZvdXIgd2F2ZXMvY29yZTsgc3RhcnQgb2Zm
c2V0PXJvdytjb2x1bW4gKDAuLjYpOyA1MTIgcHJvZHVjdHMgYW5kIGV2ZXJ5IHBhcnRpYWwtc3Vt
IHdyaXRlIGNoZWNrZWQNClBBUkFMTEVMIFBBU1M6IDE2IG11bHRpcGxpZXJzIGFjdGl2ZSB0b2dl
dGhlciBmb3IgOCBjbG9ja3MvcnVuOyAxNSBEU1AgKyAxIGxvZ2ljIFJUTCBicmFuY2hlczsgc3Rh
Z2dlcmVkIGRvbmUgcHVsc2VzIGNvbGxlY3RlZDsgNCBDIHJlYWRzL2NvcmU7IG5vIEMgUkFNIGNv
bGxpc2lvbnMNClBST1RPQ09MIFBBU1M6IG1pc3NpbmcgdGlsZSAxNSAvIGFyYml0cmFyeSBsb2Fk
IG9yZGVyIC8gcmVwZWF0ZWQgd3JpdGVzOyB3cml0ZS9zdGFydCBwcmlvcml0eTsgYnVzeSBsb2Fk
L3N0YXJ0IHJlamVjdGlvbjsgcGVyaW9kaWMgYW5kIGxvbmcgZmlyc3QvbGFzdC1vdXRwdXQgc3Rh
bGxzOyByZXVzZTsgYWxsIDMyIGluZGl2aWR1YWwgdGlsZSB1cGRhdGVzOyByZXNldCBkdXJpbmcg
ZmV0Y2gvZm9yd2FyZC9jb21wdXRlL291dHB1dA0KdGIvdGJfbWF0bXVsOHg4X3RvcC5zdjoyNzE6
ICRmaW5pc2ggY2FsbGVkIGF0IDM4MzUxNjAwMCAoMXBzKQ0K
__MATMUL16_FILE_04__

cat > "$destination/rtl/matmul8x8_dataflow.sv" <<'__MATMUL16_FILE_05__'
`timescale 1ns/1ps
`default_nettype none

// Four-by-four physical core mesh. Each core owns C[2x2] and one multiplier.
// C(R,S) = sum(K=0..3) A(R,K)*B(K,S). Each letter is a 2x2 tile.
// A moves right, B moves down, one registered hop per clock.
// Core(r,c) accepts each wave at offset r+c. All cores finish before next K.
// Core33 (GID=15) uses logic multiplication; all other cores prefer DSP.
module matmul8x8_dataflow #(
    parameter integer ELEM_W = 16,
    parameter integer ACC_W = 2*ELEM_W+3
) (
    input wire clk, rst,
    input wire start,
    output wire start_ready, busy,
    output logic done,
    output wire a_rd_en,
    output wire [3:0] a_rd_tile_id,
    input wire [4*ELEM_W-1:0] a_rd_tile_data,
    input wire a_rd_valid,
    output wire b_rd_en,
    output wire [3:0] b_rd_tile_id,
    input wire [4*ELEM_W-1:0] b_rd_tile_data,
    input wire b_rd_valid,
    output wire result_valid,
    input wire result_ready,
    output wire [5:0] result_addr,
    output wire signed [ACC_W-1:0] result_data
);
    typedef enum logic [2:0] {IDLE, FETCH_REQ, FETCH_WAIT, INJECT,
                             WAIT_DONE, READ_C, EMIT_C} state_t;
    state_t state;
    logic [1:0] k_block, fetch_slot, inject_cycle;
    logic a_seen, b_seen;
    logic [15:0] done_mask;
    logic [5:0] out_index;
    logic [4*ELEM_W-1:0] a_edge [0:3];
    logic [4*ELEM_W-1:0] b_edge [0:3];
    wire first_chunk = k_block == 2'd0;
    wire accept_start = start && start_ready;
    wire [15:0] core_start, core_ready, core_busy, core_done, core_forward_valid;
    wire [15:0] core_read_ready, core_read_valid;
    wire signed [ACC_W-1:0] core_read_data [0:15];

    assign start_ready = !rst && state == IDLE;
    assign busy = !rst && state != IDLE;
    assign a_rd_en = !rst && state == FETCH_REQ;
    assign b_rd_en = !rst && state == FETCH_REQ;
    assign a_rd_tile_id = {fetch_slot, k_block}; // A(slot,K)
    assign b_rd_tile_id = {k_block, fetch_slot}; // B(K,slot)
    assign result_valid = !rst && state == EMIT_C;
    assign result_addr = out_index;
    // Full address {row[2:0],col[2:0]}; tile coordinates drop each low bit.
    wire [3:0] output_core = {out_index[5:4], out_index[2:1]};
    assign result_data = core_read_data[output_core];

    // Prefetch the next C on the current output handshake: one scalar/clock.
    wire want_read = !rst && ((state == READ_C) ||
                         (state == EMIT_C && result_ready && out_index != 6'd63));
    wire [5:0] next_index = state == EMIT_C ? out_index + 6'd1 : out_index;
    wire [3:0] next_core = {next_index[5:4], next_index[2:1]};
    wire [1:0] next_dest = {next_index[3], next_index[0]};

    // One outstanding request per memory. Independently latch each response.
    always_ff @(posedge clk) begin
        if (!rst && state == FETCH_WAIT) begin
            if (a_rd_valid && !a_seen) a_edge[fetch_slot] <= a_rd_tile_data;
            if (b_rd_valid && !b_seen) b_edge[fetch_slot] <= b_rd_tile_data;
        end
    end
    always_ff @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            k_block <= '0;
            fetch_slot <= '0;
            inject_cycle <= '0;
            a_seen <= 1'b0;
            b_seen <= 1'b0;
            done_mask <= '0;
            out_index <= '0;
            done <= 1'b0;
        end else begin
            done <= 1'b0;
            case (state)
                IDLE: if (accept_start) begin
                    k_block <= 2'd0;
                    fetch_slot <= 2'd0;
                    done_mask <= '0;
                    out_index <= '0;
                    state <= FETCH_REQ;
                end
                FETCH_REQ: begin
                    a_seen <= 1'b0;
                    b_seen <= 1'b0;
                    state <= FETCH_WAIT;
                end
                FETCH_WAIT: begin
                    if (a_rd_valid) a_seen <= 1'b1;
                    if (b_rd_valid) b_seen <= 1'b1;
                    if ((a_seen || a_rd_valid) && (b_seen || b_rd_valid)) begin
                        if (fetch_slot == 2'd3) begin
                            if (&core_ready) begin
                                inject_cycle <= 2'd0;
                                done_mask <= '0;
                                state <= INJECT;
                            end
                        end else begin
                            fetch_slot <= fetch_slot + 2'd1;
                            state <= FETCH_REQ;
                        end
                    end
                end
                INJECT: begin
                    // Row r and column r enter at t=r, r=0..3.
                    // The bottom-right core receives at t=6, during WAIT_DONE.
                    if (inject_cycle == 2'd3) state <= WAIT_DONE;
                    else inject_cycle <= inject_cycle + 2'd1;
                end
                WAIT_DONE: begin
                    done_mask <= done_mask | core_done;
                    if (&(done_mask | core_done)) begin
                        if (k_block != 2'd3) begin
                            k_block <= k_block + 2'd1;
                            fetch_slot <= 2'd0;
                            state <= FETCH_REQ;
                        end else begin
                            out_index <= 6'd0;
                            state <= READ_C;
                        end
                    end
                end
                READ_C: if (core_read_ready[next_core]) state <= EMIT_C;
                EMIT_C: if (result_ready) begin
                    if (out_index == 6'd63) begin
                        done <= 1'b1;
                        state <= IDLE;
                    end else begin
                        out_index <= out_index + 6'd1;
                        if (!core_read_ready[next_core]) state <= READ_C;
                    end
                end
                default: state <= IDLE;
            endcase
        end
    end

    wire [4*ELEM_W-1:0] a_link [0:3][0:4];
    wire [4*ELEM_W-1:0] b_link [0:4][0:3];
    wire a_valid [0:3][0:4];
    wire b_valid [0:4][0:3];
    genvar r,c;
    generate
        for (r=0; r<4; r=r+1) begin : G_A_EDGE
            assign a_link[r][0] = a_edge[r];
            assign a_valid[r][0] = !rst && state == INJECT && inject_cycle == 2'(r);
        end
        for (c=0; c<4; c=c+1) begin : G_B_EDGE
            assign b_link[0][c] = b_edge[c];
            assign b_valid[0][c] = !rst && state == INJECT && inject_cycle == 2'(c);
        end
        for (r=0; r<4; r=r+1) begin : G_ROW
            for (c=0; c<4; c=c+1) begin : G_COL
                localparam integer GID = 4*r+c;
                assign core_start[GID] = a_valid[r][c] && b_valid[r][c];
                assign a_valid[r][c+1] = core_forward_valid[GID];
                assign b_valid[r+1][c] = core_forward_valid[GID];
                tile_c2x2_1mul #(.ELEM_W(ELEM_W), .ACC_W(ACC_W),
                                 .USE_LOGIC_MULT(GID == 15)) core (
                    .clk(clk), .rst(rst), .start(core_start[GID]), .first_chunk(first_chunk),
                    .a_tile_data(a_link[r][c]), .b_tile_data(b_link[r][c]),
                    .start_ready(core_ready[GID]), .busy(core_busy[GID]), .done(core_done[GID]),
                    .a_forward_data(a_link[r][c+1]), .b_forward_data(b_link[r+1][c]),
                    .forward_valid(core_forward_valid[GID]),
                    .c_rd_en(want_read && next_core == 4'(GID)), .c_rd_addr(next_dest),
                    .c_rd_ready(core_read_ready[GID]), .c_rd_data(core_read_data[GID]),
                    .c_rd_valid(core_read_valid[GID])
                );
            end
        end
    endgenerate
endmodule
`default_nettype wire
__MATMUL16_FILE_05__

cat > "$destination/rtl/matmul8x8_top.sv" <<'__MATMUL16_FILE_06__'
`timescale 1ns/1ps
`default_nettype none

// Full 8x8 accelerator, 4x4 core mesh, 2x2 tiles, 15 DSP + 1 logic preference.
// Load sixteen tiles of A and sixteen of B before start.
// The 64-bit tile bus is an INTERNAL interface, not a board pinout.
module matmul8x8_top #(
    parameter integer ELEM_W = 16,
    parameter integer ACC_W = 2*ELEM_W+3
) (
    input wire clk, rst,
    input wire load_valid,
    output wire load_ready,
    input wire load_matrix, // 0=A, 1=B
    input wire [3:0] load_tile_id,
    input wire [4*ELEM_W-1:0] load_tile_data,
    input wire start,
    output wire start_ready, busy, done,
    output wire result_valid,
    input wire result_ready,
    output wire [5:0] result_addr,
    output wire signed [ACC_W-1:0] result_data
);
    logic [15:0] loaded_a, loaded_b;
    wire engine_ready;
    wire load_accept = load_valid && load_ready;
    wire engine_start = start && start_ready;
    assign load_ready = !rst && engine_ready;
    // Input writes take priority over start, even if all tiles are loaded.
    assign start_ready = !rst && engine_ready && (&loaded_a) && (&loaded_b) && !load_valid;
    always_ff @(posedge clk) begin
        if (rst) begin loaded_a <= '0; loaded_b <= '0; end
        else if (load_accept) begin
            if (!load_matrix) loaded_a[load_tile_id] <= 1'b1;
            else loaded_b[load_tile_id] <= 1'b1;
        end
    end
    wire a_rd_en, b_rd_en, a_rd_valid, b_rd_valid;
    wire [3:0] a_rd_tile_id, b_rd_tile_id;
    wire [4*ELEM_W-1:0] a_rd_tile_data, b_rd_tile_data;
    tile_bram #(.ELEM_W(ELEM_W)) u_a_bram (
        .clk(clk), .rst(rst), .wr_en(load_accept && !load_matrix),
        .wr_tile_id(load_tile_id), .wr_tile_data(load_tile_data),
        .rd_en(a_rd_en), .rd_tile_id(a_rd_tile_id), .rd_tile_data(a_rd_tile_data), .rd_valid(a_rd_valid)
    );
    tile_bram #(.ELEM_W(ELEM_W)) u_b_bram (
        .clk(clk), .rst(rst), .wr_en(load_accept && load_matrix),
        .wr_tile_id(load_tile_id), .wr_tile_data(load_tile_data),
        .rd_en(b_rd_en), .rd_tile_id(b_rd_tile_id), .rd_tile_data(b_rd_tile_data), .rd_valid(b_rd_valid)
    );
    matmul8x8_dataflow #(.ELEM_W(ELEM_W), .ACC_W(ACC_W)) u_dataflow (
        .clk(clk), .rst(rst), .start(engine_start), .start_ready(engine_ready), .busy(busy), .done(done),
        .a_rd_en(a_rd_en), .a_rd_tile_id(a_rd_tile_id), .a_rd_tile_data(a_rd_tile_data), .a_rd_valid(a_rd_valid),
        .b_rd_en(b_rd_en), .b_rd_tile_id(b_rd_tile_id), .b_rd_tile_data(b_rd_tile_data), .b_rd_valid(b_rd_valid),
        .result_valid(result_valid), .result_ready(result_ready), .result_addr(result_addr), .result_data(result_data)
    );
endmodule
`default_nettype wire
__MATMUL16_FILE_06__

cat > "$destination/rtl/tile_bram.sv" <<'__MATMUL16_FILE_07__'
`timescale 1ns/1ps
`default_nettype none

// One 8x8 matrix: sixteen 2x2 tiles, one packed tile per synchronous read.
// tile_id=4*tile_row+tile_column. Layout: {x11,x10,x01,x00}.
module tile_bram #(
    parameter integer ELEM_W = 16
) (
    input wire clk, rst,
    input wire wr_en,
    input wire [3:0] wr_tile_id,
    input wire [4*ELEM_W-1:0] wr_tile_data,
    input wire rd_en,
    input wire [3:0] rd_tile_id,
    output logic [4*ELEM_W-1:0] rd_tile_data,
    output logic rd_valid
);
    localparam integer TILE_W = 4*ELEM_W;
    (* ramstyle = "M9K" *) logic [TILE_W-1:0] mem [0:15];
    always_ff @(posedge clk) begin
        if (rst) rd_valid <= 1'b0;
        else rd_valid <= rd_en;
    end
    // Do not reset the memory or payload registers; only their valid state.
    always_ff @(posedge clk) begin
        if (!rst && wr_en) mem[wr_tile_id] <= wr_tile_data;
    end
    always_ff @(posedge clk) begin
        if (!rst && rd_en) rd_tile_data <= mem[rd_tile_id];
    end
endmodule
`default_nettype wire
__MATMUL16_FILE_07__

cat > "$destination/rtl/tile_c2x2_1mul.sv" <<'__MATMUL16_FILE_08__'
`timescale 1ns/1ps
`default_nettype none

// One C[2x2] tile and one multiplier. Four calls complete an 8x8 C tile:
// first_chunk=1: C=A*B; first_chunk=0: C=C+A*B.
// Each call issues 8 products, then drains the final write (9 clocks).
// Input layout: {x11,x10,x01,x00}; x00 occupies the least significant bits.
// USE_LOGIC_MULT changes implementation preference, never pipeline latency.
module tile_c2x2_1mul #(
    parameter integer ELEM_W = 16,
    parameter integer ACC_W = 2*ELEM_W+3,
    parameter bit USE_LOGIC_MULT = 1'b0
) (
    input wire clk, rst,
    input wire start, first_chunk,
    input wire [4*ELEM_W-1:0] a_tile_data, b_tile_data,
    output wire start_ready, busy,
    output logic done,

    output wire [4*ELEM_W-1:0] a_forward_data, b_forward_data,
    output logic forward_valid,

    input wire c_rd_en,
    input wire [1:0] c_rd_addr,
    output wire c_rd_ready,
    output wire signed [ACC_W-1:0] c_rd_data,
    output logic c_rd_valid
);
    localparam integer PROD_W = 2*ELEM_W;
    typedef enum logic [1:0] {IDLE, ISSUE, DRAIN} state_t;
    state_t state;
    logic [4*ELEM_W-1:0] a_buf, b_buf;
    logic [2:0] issue_index; // {k,row,column}, each field is one bit
    logic first_latched, initialized;
    wire k = issue_index[2];
    wire [1:0] dest = issue_index[1:0];
    wire [1:0] a_index = {dest[1], k};
    wire [1:0] b_index = {k, dest[0]};
    wire signed [ELEM_W-1:0] a_value = $signed(a_buf[a_index*ELEM_W +: ELEM_W]);
    wire signed [ELEM_W-1:0] b_value = $signed(b_buf[b_index*ELEM_W +: ELEM_W]);

    // The same input registers supply computation and registered mesh hops.
    assign a_forward_data = a_buf;
    assign b_forward_data = b_buf;
    assign start_ready = !rst && state == IDLE && (first_chunk || initialized);
    assign busy = !rst && state != IDLE;
    wire accept_start = start && start_ready;
    assign c_rd_ready = !rst && state == IDLE && initialized && !start;
    wire accept_read = c_rd_en && c_rd_ready;
    wire issue = !rst && state == ISSUE;

    wire signed [PROD_W-1:0] product_comb;
    generate
        if (USE_LOGIC_MULT) begin : G_LOGIC_MULT
            (* multstyle = "logic" *) wire signed [PROD_W-1:0] mult_result;
            assign mult_result = a_value * b_value;
            assign product_comb = mult_result;
        end else begin : G_DSP_MULT
            (* multstyle = "dsp" *) wire signed [PROD_W-1:0] mult_result;
            assign mult_result = a_value * b_value;
            assign product_comb = mult_result;
        end
    endgenerate
    logic signed [PROD_W-1:0] product;
    logic product_valid, product_first;
    logic [1:0] product_dest;
    wire signed [ACC_W-1:0] product_extended =
        {{(ACC_W-PROD_W){product[PROD_W-1]}}, product};

    // Keep C in RAM, not four wide, dynamically indexed resettable registers.
    // dest=0,1,2,3 are read in sequence; writeback lags one clock. No collision.
    (* ramstyle = "M9K, no_rw_check" *) logic signed [ACC_W-1:0] c_mem [0:3];
    logic signed [ACC_W-1:0] c_q;
    wire mem_rd_en = issue || accept_read;
    wire [1:0] mem_rd_addr = issue ? dest : c_rd_addr;
    wire mem_wr_en = !rst && product_valid;
    wire signed [ACC_W-1:0] c_next = product_first ? product_extended : c_q + product_extended;
    assign c_rd_data = c_q;
    always_ff @(posedge clk) begin
        if (mem_rd_en) c_q <= c_mem[mem_rd_addr];
        if (mem_wr_en) c_mem[product_dest] <= c_next;
    end
    always_ff @(posedge clk) begin
        if (accept_start) begin a_buf <= a_tile_data; b_buf <= b_tile_data; end
        if (issue) product <= product_comb;
    end
    always_ff @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            issue_index <= '0;
            first_latched <= 1'b0;
            initialized <= 1'b0;
            product_valid <= 1'b0;
            product_first <= 1'b0;
            product_dest <= '0;
            c_rd_valid <= 1'b0;
            done <= 1'b0;
            forward_valid <= 1'b0;
        end else begin
            done <= 1'b0;
            forward_valid <= accept_start;
            c_rd_valid <= accept_read;
            product_valid <= issue;
            if (issue) begin
                product_dest <= dest;
                product_first <= first_latched && !k;
            end
            case (state)
                IDLE: if (accept_start) begin
                    first_latched <= first_chunk;
                    initialized <= 1'b0;
                    issue_index <= 3'd0;
                    state <= ISSUE;
                end
                ISSUE: if (issue_index == 3'd7) state <= DRAIN;
                       else issue_index <= issue_index + 3'd1;
                DRAIN: if (product_valid) begin
                    initialized <= 1'b1;
                    done <= 1'b1;
                    state <= IDLE;
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule
`default_nettype wire
__MATMUL16_FILE_08__

cat > "$destination/tb/tb_matmul8x8_top.sv" <<'__MATMUL16_FILE_09__'
`timescale 1ns/1ps
`default_nettype none
module tb_matmul8x8_top;
    parameter integer ELEM_W=16;
    localparam integer ACC_W=2*ELEM_W+3;
    reg clk=0;
    always #5 clk=~clk;
    reg rst=1,start=0,load_valid=0,load_matrix=0,result_ready=0;
    reg [3:0] load_tile_id=0;
    reg [4*ELEM_W-1:0] load_tile_data=0;
    wire load_ready,start_ready,busy,done,result_valid;
    wire [5:0] result_addr;
    wire signed [ACC_W-1:0] result_data;
    reg signed [ELEM_W-1:0] mat_a [0:7][0:7],mat_b [0:7][0:7];
    reg [31:0] rng=32'hbb67ae85;
    integer tick=0,pass_count=0;
    integer read_a_count,read_b_count,parallel_peak,full_parallel_cycles,active_now,mi;
    reg [15:0] read_a_mask,read_b_mask;
    integer issues [0:15],writes [0:15],packets [0:15],finishes [0:15],c_reads [0:15];
    integer wave_start [0:3];
    wire [15:0] issue_bus;
    matmul8x8_top #(.ELEM_W(ELEM_W),.ACC_W(ACC_W)) dut (
        .clk(clk),.rst(rst),.load_valid(load_valid),.load_ready(load_ready),
        .load_matrix(load_matrix),.load_tile_id(load_tile_id),.load_tile_data(load_tile_data),
        .start(start),.start_ready(start_ready),.busy(busy),.done(done),
        .result_valid(result_valid),.result_ready(result_ready),.result_addr(result_addr),.result_data(result_data)
    );
    always @(posedge clk) tick=tick+1;
    function automatic [31:0] random_word;
        reg [31:0] v;
        begin
            v=rng; v=v^(v<<13); v=v^(v>>17); v=v^(v<<5);
            rng=v; random_word=v;
        end
    endfunction
    always @(posedge clk) begin
        if(rst || dut.u_dataflow.accept_start) begin
            read_a_count=0;read_b_count=0;read_a_mask=0;read_b_mask=0;
            parallel_peak=0;full_parallel_cycles=0;
        end else if(busy) begin
            if(dut.a_rd_en) begin
                if(read_a_mask[dut.a_rd_tile_id]) $fatal(1,"A tile read more than once");
                read_a_mask[dut.a_rd_tile_id]=1;read_a_count=read_a_count+1;
            end
            if(dut.b_rd_en) begin
                if(read_b_mask[dut.b_rd_tile_id]) $fatal(1,"B tile read more than once");
                read_b_mask[dut.b_rd_tile_id]=1;read_b_count=read_b_count+1;
            end
            active_now=0;
            for(mi=0;mi<16;mi=mi+1)
                if(issue_bus[mi]) active_now=active_now+1;
            if(active_now>parallel_peak) parallel_peak=active_now;
            if(active_now==16) full_parallel_cycles=full_parallel_cycles+1;
            if(result_valid && !result_ready && dut.u_dataflow.want_read)
                $fatal(1,"Read-ahead continued during output stall");
        end
    end
    genvar gr,gc;
    generate for(gr=0;gr<4;gr=gr+1) begin: CHECK_ROW
        for(gc=0;gc<4;gc=gc+1) begin: CHECK_COL
            localparam integer GID=4*gr+gc;
            assign issue_bus[GID]=dut.u_dataflow.G_ROW[gr].G_COL[gc].core.issue;
            initial if (dut.u_dataflow.G_ROW[gr].G_COL[gc].core.USE_LOGIC_MULT !== (GID==15))
                $fatal(1,"Wrong multiplier implementation selection");
            integer r,c,k,d;
            longint signed partial [0:3];
            longint signed av,bv,next_sum;
            always @(posedge clk) begin
                if(rst || dut.u_dataflow.accept_start) begin
                    issues[GID]=0;writes[GID]=0;packets[GID]=0;finishes[GID]=0;c_reads[GID]=0;
                    for(d=0;d<4;d=d+1) partial[d]=0;
                end else begin
                    if(dut.u_dataflow.a_valid[gr][gc] !== dut.u_dataflow.b_valid[gr][gc])
                        $fatal(1,"A/B arrival mismatch core=%0d",GID);
                    if(dut.u_dataflow.core_start[GID]) begin
                        if(!dut.u_dataflow.core_ready[GID]) $fatal(1,"Packet sent to unready core");
                        if(packets[GID]>=4 || dut.u_dataflow.k_block !== 2'(packets[GID]))
                            $fatal(1,"Unexpected wave number");
                        if(dut.u_dataflow.first_chunk !== (packets[GID]==0)) $fatal(1,"Incorrect first_chunk");
                        for(r=0;r<2;r=r+1) for(c=0;c<2;c=c+1) begin
                            if(dut.u_dataflow.a_link[gr][gc][(2*r+c)*ELEM_W +: ELEM_W] !== mat_a[2*gr+r][2*packets[GID]+c])
                                $fatal(1,"Incorrect A packet");
                            if(dut.u_dataflow.b_link[gr][gc][(2*r+c)*ELEM_W +: ELEM_W] !== mat_b[2*packets[GID]+r][2*gc+c])
                                $fatal(1,"Incorrect B packet");
                        end
                        packets[GID]=packets[GID]+1;
                    end
                    if(dut.u_dataflow.G_ROW[gr].G_COL[gc].core.issue) begin
                        d=issues[GID]%4;k=issues[GID]/4;
                        if(issues[GID]>=32 || dut.u_dataflow.G_ROW[gr].G_COL[gc].core.dest !== 2'(d))
                            $fatal(1,"Incorrect issue sequence");
                        if(dut.u_dataflow.G_ROW[gr].G_COL[gc].core.a_value !== mat_a[2*gr+d/2][k] ||
                           dut.u_dataflow.G_ROW[gr].G_COL[gc].core.b_value !== mat_b[k][2*gc+d%2])
                            $fatal(1,"Incorrect operands at core=%0d issue=%0d",GID,issues[GID]);
                        issues[GID]=issues[GID]+1;
                    end
                    if(dut.u_dataflow.G_ROW[gr].G_COL[gc].core.mem_wr_en) begin
                        d=writes[GID]%4;k=writes[GID]/4;
                        if(writes[GID]>=32 || dut.u_dataflow.G_ROW[gr].G_COL[gc].core.product_dest !== 2'(d))
                            $fatal(1,"Incorrect partial-sum write address");
                        av=mat_a[2*gr+d/2][k];bv=mat_b[k][2*gc+d%2];next_sum=partial[d]+av*bv;
                        if($signed(dut.u_dataflow.G_ROW[gr].G_COL[gc].core.c_next) !== next_sum)
                            $fatal(1,"Incorrect partial sum core=%0d dest=%0d k=%0d",GID,d,k);
                        partial[d]=next_sum;writes[GID]=writes[GID]+1;
                        if(dut.u_dataflow.G_ROW[gr].G_COL[gc].core.mem_rd_en &&
                           dut.u_dataflow.G_ROW[gr].G_COL[gc].core.mem_rd_addr == dut.u_dataflow.G_ROW[gr].G_COL[gc].core.product_dest)
                            $fatal(1,"C RAM collision");
                    end
                    if(dut.u_dataflow.core_done[GID]) finishes[GID]=finishes[GID]+1;
                    if(dut.u_dataflow.G_ROW[gr].G_COL[gc].core.accept_read) c_reads[GID]=c_reads[GID]+1;
                end
            end
            // Offset measured before the sampling edge, tick stable here.
            always @(negedge clk) if(!rst && dut.u_dataflow.core_start[GID]) begin
                if(GID==0) wave_start[dut.u_dataflow.k_block]=tick;
                else if(tick-wave_start[dut.u_dataflow.k_block]!=gr+gc)
                    $fatal(1,"Tile hop is not one clock");
            end
        end
    end endgenerate

    task automatic fill_matrices(input integer mode);
        integer i,j;
        begin
            for(i=0;i<8;i=i+1) for(j=0;j<8;j=j+1) begin
                mat_a[i][j]=ELEM_W'(random_word());mat_b[i][j]=ELEM_W'(random_word());
                case(mode)
                    0: begin mat_a[i][j]=0;mat_b[i][j]=0;end
                    1: mat_b[i][j]=ELEM_W'(i==j);
                    2: mat_a[i][j]=ELEM_W'(i==j);
                    3: begin mat_a[i][j]=ELEM_W'(8*i+j-32);mat_b[i][j]=ELEM_W'(31-8*i-j);end
                    4: begin mat_a[i][j]=ELEM_W'(-(1<<(ELEM_W-1)));mat_b[i][j]=mat_a[i][j];end
                    5: begin mat_a[i][j]=ELEM_W'((1<<(ELEM_W-1))-1);mat_b[i][j]=mat_a[i][j];end
                    6: begin mat_a[i][j]=ELEM_W'(-(1<<(ELEM_W-1)));mat_b[i][j]=ELEM_W'((1<<(ELEM_W-1))-1);end
                    7: begin
                        mat_a[i][j]=(i+j)%2 ? ELEM_W'(-(1<<(ELEM_W-1))) : ELEM_W'((1<<(ELEM_W-1))-1);
                        mat_b[i][j]=(i*j)%2 ? ELEM_W'(-(1<<(ELEM_W-1))) : ELEM_W'((1<<(ELEM_W-1))-1);
                    end
                    default: if(mode>=10 && mode<18) begin
                        if(j!=mode-10) mat_a[i][j]=0;
                        if(i!=mode-10) mat_b[i][j]=0;
                    end
                endcase
            end
        end
    endtask
    task automatic load_word(input bit matrix_b,input integer id);
        integer r,c;
        begin
            @(negedge clk);load_valid=1;load_matrix=matrix_b;load_tile_id=4'(id);start=1;
            for(r=0;r<2;r=r+1) for(c=0;c<2;c=c+1)
                load_tile_data[(2*r+c)*ELEM_W +: ELEM_W]=matrix_b ? mat_b[2*(id/4)+r][2*(id%4)+c] : mat_a[2*(id/4)+r][2*(id%4)+c];
            #1;if(!load_ready || start_ready) $fatal(1,"Write/start priority violated");
            @(posedge clk);#1;if(busy || done || result_valid) $fatal(1,"Start accepted during input write");
            @(negedge clk);load_valid=0;start=0;
        end
    endtask
    task automatic load_matrices;
        integer id;
        begin
            for(id=0;id<16;id=id+1) load_word(0,id);
            for(id=0;id<16;id=id+1) load_word(1,id);
        end
    endtask
    task automatic reject_incomplete;
        begin
            @(negedge clk);start=1;load_valid=0;result_ready=0;
            repeat(3) begin
                @(posedge clk);#1;
                if(start_ready || busy || done || result_valid) $fatal(1,"Incomplete matrices accepted");
            end
            @(negedge clk);start=0;
        end
    endtask
    task automatic run_matrix(input bit stalls);
        integer elapsed,started,first_valid,received,k,g,first_hold,last_hold;
        longint signed expected,av,bv;
        reg was_stalled;
        reg [5:0] saved_addr;
        reg signed [ACC_W-1:0] saved_data;
        begin
            @(negedge clk);
            if(!start_ready) $fatal(1,"Top not ready after input loading");
            start=1;result_ready=0;
            @(posedge clk);#1;
            started=tick;elapsed=0;first_valid=0;received=0;was_stalled=0;
            first_hold=0;last_hold=0;
            if(!busy || start_ready || load_ready) $fatal(1,"Start was not accepted");
            while(!done) begin
                @(negedge clk);
                start=(elapsed==3 || elapsed==105);
                load_valid=(elapsed==10 || elapsed==110);load_matrix=1;load_tile_id=2;load_tile_data='1;
                result_ready=stalls ? (elapsed%7!=0 && elapsed%7!=1) : 1;
                // Long stalls at both ends catch prefetch and premature-done bugs.
                if(stalls && result_valid && result_addr==0 && first_hold<9) begin
                    result_ready=0;first_hold=first_hold+1;
                end
                if(stalls && result_valid && result_addr==63 && last_hold<11) begin
                    result_ready=0;last_hold=last_hold+1;
                end
                @(posedge clk);
                if(load_valid && load_ready) $fatal(1,"Input write accepted while busy");
                if(start && start_ready) $fatal(1,"Start accepted while busy");
                if(was_stalled && (!result_valid || result_addr !== saved_addr || result_data !== saved_data))
                    $fatal(1,"Output changed during backpressure");
                if(result_valid && result_ready) begin
                    if(received>=64 || result_addr !== 6'(received)) $fatal(1,"Wrong output order/count");
                    expected=0;
                    for(k=0;k<8;k=k+1) begin av=mat_a[received/8][k];bv=mat_b[k][received%8];expected=expected+av*bv;end
                    if($signed(result_data) !== expected) $fatal(1,"C[%0d] got=%0d expected=%0d",received,$signed(result_data),expected);
                    received=received+1;
                end
                was_stalled=result_valid && !result_ready;saved_addr=result_addr;saved_data=result_data;
                #1;elapsed=tick-started;
                if(result_valid && first_valid==0) first_valid=elapsed;
                if(elapsed>500) $fatal(1,"Matrix timeout");
            end
            if(received!=64 || busy || result_valid || !start_ready || !load_ready) $fatal(1,"Invalid final handshake");
            if(read_a_count!=16 || read_b_count!=16 || read_a_mask!=16'hffff || read_b_mask!=16'hffff)
                $fatal(1,"Input read count incorrect");
            if(parallel_peak!=16 || full_parallel_cycles!=8) $fatal(1,"Core parallelism incorrect");
            for(g=0;g<16;g=g+1)
                if(issues[g]!=32 || writes[g]!=32 || packets[g]!=4 || finishes[g]!=4 || c_reads[g]!=4)
                    $fatal(1,"Per-core count incorrect core=%0d issue=%0d write=%0d packet=%0d done=%0d read=%0d",g,issues[g],writes[g],packets[g],finishes[g],c_reads[g]);
            if(first_valid!=101 || (!stalls && elapsed!=165)) $fatal(1,"Unexpected latency: valid=%0d done=%0d",first_valid,elapsed);
            if(stalls && (first_hold!=9 || last_hold!=11)) $fatal(1,"Endpoint stall was not exercised");
            if(pass_count<9) $display("PASS sample_%0d first_valid=%0d done_cycles=%0d input_tile_reads=%0d",pass_count,first_valid,elapsed,read_a_count+read_b_count);
            pass_count=pass_count+1;
            @(negedge clk);start=0;load_valid=0;result_ready=0;
            @(posedge clk);#1;if(done) $fatal(1,"done is not one cycle");
        end
    endtask
    task automatic abort_and_retry(input integer edges);
        integer n;
        begin
            @(negedge clk);start=1;load_valid=0;result_ready=0;
            @(posedge clk);#1;
            @(negedge clk);start=0;
            for(n=0;n<edges;n=n+1) begin @(posedge clk);#1;end
            @(negedge clk);rst=1;
            repeat(2) begin @(posedge clk);#1;if(busy || done || result_valid || load_ready || start_ready) $fatal(1,"Reset failed");end
            @(negedge clk);rst=0;
            reject_incomplete();load_matrices();run_matrix(0);
        end
    endtask
    integer pattern,iteration,id,r,c,m;
    initial begin
        if($test$plusargs("vcd")) begin $dumpfile("build/matmul8x8_top.vcd");$dumpvars(0,tb_matmul8x8_top);end
        repeat(3) @(negedge clk);rst=0;
        reject_incomplete();fill_matrices(3);load_word(0,0);load_word(0,1);reject_incomplete();
        // Load in nonsequential order, repeat tiles, and leave high mask bits missing.
        for(id=14;id>=0;id=id-1) load_word(0,id);
        for(id=0;id<16;id=id+1) if((5*id+3)%16 != 15) load_word(1,(5*id+3)%16);
        reject_incomplete();load_word(0,15);reject_incomplete();
        load_word(0,0);reject_incomplete();load_word(1,15);run_matrix(0);
        for(pattern=0;pattern<8;pattern=pattern+1) begin fill_matrices(pattern);load_matrices();run_matrix(pattern%2);end
        for(pattern=10;pattern<18;pattern=pattern+1) begin fill_matrices(pattern);load_matrices();run_matrix(0);end
        for(iteration=0;iteration<100;iteration=iteration+1) begin fill_matrices(99);load_matrices();run_matrix(iteration%2);end
        repeat(4) run_matrix(0);
        abort_and_retry(2);abort_and_retry(11);abort_and_retry(17);abort_and_retry(105);
        for(m=0;m<2;m=m+1) for(id=0;id<16;id=id+1) begin
            for(r=0;r<2;r=r+1) for(c=0;c<2;c=c+1)
                if(m==0) mat_a[2*(id/4)+r][2*(id%4)+c]=ELEM_W'(random_word());
                else mat_b[2*(id/4)+r][2*(id%4)+c]=ELEM_W'(random_word());
            load_word(1'(m),id);run_matrix(1);
        end
        $display("ALL PASS: %0d full 8x8 matrix products, ELEM_W=%0d ACC_W=%0d",pass_count,ELEM_W,ACC_W);
        $display("DATAFLOW PASS: 16 A + 16 B tile reads (128 scalars); four waves/core; start offset=row+column (0..6); 512 products and every partial-sum write checked");
        $display("PARALLEL PASS: 16 multipliers active together for 8 clocks/run; 15 DSP + 1 logic RTL branches; staggered done pulses collected; 4 C reads/core; no C RAM collisions");
        $display("PROTOCOL PASS: missing tile 15 / arbitrary load order / repeated writes; write/start priority; busy load/start rejection; periodic and long first/last-output stalls; reuse; all 32 individual tile updates; reset during fetch/forward/compute/output");
        $finish;
    end
    initial begin #5000000;$fatal(1,"Global timeout");end
endmodule
`default_nettype wire
__MATMUL16_FILE_09__

cat > "$destination/quartus/matmul8x8_tile2x2.qpf" <<'__MATMUL16_FILE_10__'
PROJECT_REVISION = "matmul8x8_tile2x2"
__MATMUL16_FILE_10__

cat > "$destination/quartus/matmul8x8_tile2x2.qsf" <<'__MATMUL16_FILE_11__'
# Accelerator-only resource/timing project. NOT a board programming project.
# All component interfaces are virtual except clk; clk has no board pinout.
# Default ELEM_W=16, ACC_W=35. Synthesis/Fitter has not been run for this package.
set_global_assignment -name FAMILY "Cyclone IV E"
set_global_assignment -name DEVICE EP4CE6E22C8
set_global_assignment -name TOP_LEVEL_ENTITY matmul8x8_top
set_global_assignment -name PROJECT_OUTPUT_DIRECTORY output_files
set_global_assignment -name ALLOW_ANY_RAM_SIZE_FOR_RECOGNITION ON
set_global_assignment -name SYSTEMVERILOG_FILE ../rtl/tile_bram.sv
set_global_assignment -name SYSTEMVERILOG_FILE ../rtl/tile_c2x2_1mul.sv
set_global_assignment -name SYSTEMVERILOG_FILE ../rtl/matmul8x8_dataflow.sv
set_global_assignment -name SYSTEMVERILOG_FILE ../rtl/matmul8x8_top.sv
set_global_assignment -name SDC_FILE matmul8x8_tile2x2.sdc

# Keep the real clock for clock routing. Do not map the wide component bus
# directly onto the EP4CE6E22 package pins. Wrap the component for board use.
set_instance_assignment -name VIRTUAL_PIN ON -to rst
set_instance_assignment -name VIRTUAL_PIN ON -to load_valid
set_instance_assignment -name VIRTUAL_PIN ON -to load_ready
set_instance_assignment -name VIRTUAL_PIN ON -to load_matrix
set_instance_assignment -name VIRTUAL_PIN ON -to {load_tile_id[*]}
set_instance_assignment -name VIRTUAL_PIN ON -to {load_tile_data[*]}
set_instance_assignment -name VIRTUAL_PIN ON -to start
set_instance_assignment -name VIRTUAL_PIN ON -to start_ready
set_instance_assignment -name VIRTUAL_PIN ON -to busy
set_instance_assignment -name VIRTUAL_PIN ON -to done
set_instance_assignment -name VIRTUAL_PIN ON -to result_valid
set_instance_assignment -name VIRTUAL_PIN ON -to result_ready
set_instance_assignment -name VIRTUAL_PIN ON -to {result_addr[*]}
set_instance_assignment -name VIRTUAL_PIN ON -to {result_data[*]}
__MATMUL16_FILE_11__

cat > "$destination/quartus/matmul8x8_tile2x2.sdc" <<'__MATMUL16_FILE_12__'
# Example 50 MHz TARGET for core evaluation, not a measured achievable Fmax.
create_clock -name clk -period 20.000 [get_ports {clk}]
derive_clock_uncertainty

# Zero external delay budget for this virtual component-interface project.
# Replace these with real interface timing when integrating a board wrapper.
set_input_delay -clock clk -max 0.000 [get_ports {rst load_valid load_matrix load_tile_id[*] load_tile_data[*] start result_ready}]
set_input_delay -clock clk -min 0.000 [get_ports {rst load_valid load_matrix load_tile_id[*] load_tile_data[*] start result_ready}]
set_output_delay -clock clk -max 0.000 [all_outputs]
set_output_delay -clock clk -min 0.000 [all_outputs]
__MATMUL16_FILE_12__

chmod +x "$destination/run_sim.sh"
printf 'Created project: %s\n' "$destination"
printf 'Quartus project: %s/quartus/matmul8x8_tile2x2.qpf\n' "$destination"
printf 'All original files extracted. No simulation or compilation was run.\n'
