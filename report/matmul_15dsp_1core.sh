#!/usr/bin/env bash
# Recreate the complete matmul_15dsp_1logic project from the supplied ZIP.
# Source files are embedded as literal heredocs; generated build files
# are compressed and embedded for exact restoration. No network needed.
# Requirements: Bash, coreutils (base64), gzip. No automatic compilation.
# Usage: bash create_matmul_15dsp_1logic.sh [new_project_directory]
set -euo pipefail
set -o noclobber

if (( $# > 1 )); then
    printf "Usage: bash %s [new_project_directory]\n" "$0" >&2
    exit 2
fi

command -v base64 >/dev/null || { echo "ERROR: base64 not found" >&2; exit 127; }
command -v gzip >/dev/null || { echo "ERROR: gzip not found" >&2; exit 127; }
destination="${1:-./matmul_15dsp_1logic}"
if ! mkdir -- "$destination"; then
    echo "ERROR: choose a new destination directory with an existing parent." >&2
    exit 1
fi

cd -- "$destination"

mkdir -p -- build
mkdir -p -- reference
mkdir -p -- rtl
mkdir -p -- tb
mkdir -p -- build/timing
mkdir -p -- reference/quartus
mkdir -p -- reference/simulation
mkdir -p -- rtl/accelerator
mkdir -p -- tb/reference
mkdir -p -- reference/simulation/questa

cat > reference/quartus/matmul8x8_15dsp_1logic.qpf <<'__MATMUL_FILE_000__'
PROJECT_REVISION = "matmul8x8_15dsp_1logic"
__MATMUL_FILE_000__
chmod 664 -- reference/quartus/matmul8x8_15dsp_1logic.qpf

cat > reference/quartus/matmul8x8_15dsp_1logic.qsf <<'__MATMUL_FILE_001__'
# Analysis & Synthesis project. Board pins and timing constraints are not set.
# Use default DATA_W=16 / ACC_W=35 for the intended 15 x 18-bit hard blocks.
# BRAM_ACC revision: small 4-word accumulator banks deliberately use M9K.
set_global_assignment -name FAMILY "Cyclone IV E"
set_global_assignment -name DEVICE EP4CE6E22C8
set_global_assignment -name TOP_LEVEL_ENTITY matmul8x8_15dsp_1logic
set_global_assignment -name PROJECT_OUTPUT_DIRECTORY output_files
set_global_assignment -name ALLOW_ANY_RAM_SIZE_FOR_RECOGNITION ON
set_global_assignment -name SYSTEMVERILOG_FILE ../rtl/tiled_bram_bank.sv
set_global_assignment -name SYSTEMVERILOG_FILE ../rtl/grid_accum_bram.sv
set_global_assignment -name SYSTEMVERILOG_FILE ../rtl/pe_grid2x2_1mac_mixed.sv
set_global_assignment -name SYSTEMVERILOG_FILE ../rtl/matmul8x8_15dsp_1logic.sv
set_global_assignment -name EDA_SIMULATION_TOOL "Questa Altera FPGA (SystemVerilog)"
set_global_assignment -name EDA_TIME_SCALE "1 ps" -section_id eda_simulation
set_global_assignment -name EDA_OUTPUT_DATA_FORMAT "SYSTEMVERILOG HDL" -section_id eda_simulation
set_global_assignment -name EDA_TEST_BENCH_ENABLE_STATUS COMMAND_MACRO_MODE -section_id eda_simulation
set_global_assignment -name EDA_SIMULATION_RUN_SCRIPT ../simulation/questa/run_matmul8x8_15dsp_1logic_tb.do -section_id eda_simulation
__MATMUL_FILE_001__
chmod 664 -- reference/quartus/matmul8x8_15dsp_1logic.qsf

cat > reference/quartus/run_synthesis.ps1 <<'__MATMUL_FILE_002__'
param([string]$QuartusMap = 'quartus_map')
$ErrorActionPreference = 'Stop'
Push-Location $PSScriptRoot
try {
    $compiler = Get-Command $QuartusMap -ErrorAction Stop
    & $compiler.Source 'matmul8x8_15dsp_1logic'
    if ($LASTEXITCODE -ne 0) { throw 'Quartus Analysis & Synthesis failed.' }
    Write-Host 'Analysis & Synthesis finished. Inspect the mapping report and Technology Map Viewer.'
    Write-Host 'Expected intent at DATA_W=16: 15 hard 18x18 multipliers; G33 multiply in logic.'
    Write-Host 'This script does not run Fitter, TimeQuest, or program the FPGA.'
} finally {
    Pop-Location
}
__MATMUL_FILE_002__
chmod 664 -- reference/quartus/run_synthesis.ps1

cat > reference/simulation/questa/run_matmul8x8_15dsp_1logic_tb.do <<'__MATMUL_FILE_003__'
set tb_file ""
foreach relative_path {
    tb/tb_matmul8x8_15dsp_1logic.sv
    ../tb/tb_matmul8x8_15dsp_1logic.sv
    ../../tb/tb_matmul8x8_15dsp_1logic.sv
    ../../../tb/tb_matmul8x8_15dsp_1logic.sv
} {
    set candidate [file normalize [file join [pwd] $relative_path]]
    if {[file exists $candidate]} {
        set tb_file $candidate
        break
    }
}
if {$tb_file eq ""} {
    error "Cannot locate tb/tb_matmul8x8_15dsp_1logic.sv from [pwd]"
}

vlog -sv -work work $tb_file
vsim -t 1ps work.tb_matmul8x8_15dsp_1logic
run -all
quit -f
__MATMUL_FILE_003__
chmod 664 -- reference/simulation/questa/run_matmul8x8_15dsp_1logic_tb.do

cat > reference/.gitignore <<'__MATMUL_FILE_004__'
build/
quartus/db/
quartus/incremental_db/
quartus/output_files/
quartus/*.qws
__MATMUL_FILE_004__
chmod 664 -- reference/.gitignore

cat > reference/README.txt <<'__MATMUL_FILE_005__'
MATMUL 8x8 — 15 HARD + 1 LOGIC — BRAM_ACC REVISION
Ngày kiểm tra: 2026-11-06

1. Vì sao có bản sửa này?

Người dùng báo Fitter cần 441 LAB trong khi EP4CE6E22C8 chỉ có 392 LAB.
Thiết kế vượt 49 LAB, bằng 12,5% sức chứa LAB của chip. Log không cung cấp
bảng tài nguyên theo entity, nên chưa thể quy toàn bộ phần vượt cho một module.

Bản trước đã đáp ứng số lượng bộ nhân theo ý định RTL, nhưng điều đó chưa
đủ để bảo đảm toàn bộ mạch vừa FPGA. 64 accumulator signed35 chiếm 2.240 bit
lưu trữ trong thanh ghi; còn có mux đọc/ghi, adder, buffer và logic điều khiển.
Không được quy đổi 2.240 bit thanh ghi thành đúng 2.240 LE tiết kiệm, vì
Quartus còn đóng gói thanh ghi và logic trong các LE/LAB.

Bản BRAM_ACC chuyển 64 partial sum sang RAM và thu gọn mạng chọn đầu ra:

  Thành phần              Bản trước                 Bản BRAM_ACC
  \-----------------------------------------------------------------------
  Grid chạy song song     16                        16
  Bộ nhân/grid            1                         1
  Kiểu bộ nhân            15 dsp + G33 logic         Giữ nguyên
  Partial sum/grid        4 thanh ghi signed35      RAM 4 x 35 bit
  Đọc partial sum         Mux 4:1 tổ hợp             Cổng đọc M9K đồng bộ
  Mux truyền C            64:1, rộng 35 bit          16:1, rộng 35 bit
  Input A/B banks         8 bank packed              Giữ nguyên
  Số M9K mục tiêu         8 cho input                8 input + 16 C = 24
  Không stall đầu ra      116 chu kỳ                 116 chu kỳ

EP4CE6 có 30 M9K. Mỗi bank C dùng cấu hình simple dual-port, có thể chứa
word 35 bit trong mode rộng tối đa 36 bit. Mục tiêu 24 M9K còn dư 6 block.
Mỗi bank rất nhỏ nên hiệu suất sử dụng dung lượng RAM thấp; đổi lại giải
phóng logic và thanh ghi. Đây là lựa chọn ưu tiên diện tích trên chip này.

CHƯA CHẠY QUARTUS CHO BẢN MỚI. 24 M9K là dự kiến kiến trúc, không phải kết
quả Fitter. Cần xác nhận RAM inference, LE/LAB, multiplier mapping và timing.

2. Mở đúng phiên bản trong Quartus

Giải nén vào thư mục mới, mở:
  quartus/matmul8x8_15dsp_1logic.qpf

Top vẫn tên matmul8x8_15dsp_1logic để giữ giao diện tích hợp hiện tại.
Không thêm cùng lúc file top/PE cũ và mới vào một project.
Project có bốn file RTL:
  rtl/tiled_bram_bank.sv
  rtl/grid_accum_bram.sv             <-- FILE MỚI, bắt buộc thêm
  rtl/pe_grid2x2_1mac_mixed.sv        <-- đã sửa
  rtl/matmul8x8_15dsp_1logic.sv       <-- đã sửa

Nếu cập nhật project hiện tại, thay ba file RTL cùng tên bằng bản này và
thêm grid_accum_bram.sv; giữ pin/SDC đúng board mà bạn đã thiết lập.
Thêm vào QSF:
  set_global_assignment -name ALLOW_ANY_RAM_SIZE_FOR_RECOGNITION ON

Project đính kèm đã có dòng trên. RAM accumulator dùng thuộc tính:
  (* ramstyle = "M9K, no_rw_check" *)

Chạy Analysis & Synthesis rồi Fitter (hoặc Start Compilation trong GUI).
Trên Linux có thể chạy tổng hợp tại thư mục quartus:
  quartus_map matmul8x8_15dsp_1logic
Trên Windows:
  .\quartus\run_synthesis.ps1

Đọc các báo cáo:
  \- Analysis & Synthesis -> RAM Summary: 16 bank C rộng35, depth4 cần được
    suy luận thành RAM; ngoài ra là 8 bank A/B rộng32, depth8.
  \- Resource Utilization by Entity: so sánh logic/register của các PE.
  \- Fitter Resource Usage: số LAB phải không vượt 392; xem số M9K thực tế.
  \- Multiplier usage: mục tiêu 15 hard multiplier 18x18; nếu báo theo
    9-bit multiplier elements thì tương đương 30. G33 dùng logic.

Ảnh người dùng gửi là Flow Summary, chưa chứa Resource Utilization by Entity.
Không thể suy ra chính xác từng module chiếm bao nhiêu LE/LAB từ ảnh đó.

3. Pipeline mới không thêm chu kỳ tính

Với mỗi k, cả 16 grid cùng issue dest theo thứ tự 00, 01, 10, 11.

  Cạnh n:
    Đọc RAM C[dest] vào acc_q và chốt A*B vào product.
    Đồng thời có thể ghi kết quả của issue trước vào địa chỉ KHÁC.

  Cạnh n+1:
    Ghi acc_q + product về C[product_dest].
    Với k=0, bỏ qua acc_q cũ, ghi trực tiếp product đầu tiên.

Một địa chỉ C được tái sử dụng sau 4 chu kỳ issue; phép ghi đã hoàn tất
trước lần đọc tiếp theo. Không cần bypass dữ liệu cho cùng địa chỉ.
no_rw_check chỉ cho phép Quartus tự chọn hành vi khi collision; thiết kế
không dựa vào hành vi đó, và testbench báo lỗi nếu collision xảy ra.

Sau k=7, FSM chờ ghi xong. Cạnh thoát DRAIN đọc C[0,0], nên vào WRITE_C
đã có dữ liệu đầu tiên. Mỗi cạnh nhận một kết quả sẽ đọc trước kết quả
kế tiếp từ đúng một bank C. Nếu result_ready=0, không đọc tiếp và giữ ổn
định result_valid/result_addr/result_data. Vẫn xuất 64 ô theo row-major.

Mỗi phép nhân ma trận:
  \- 32 chu kỳ issue x 16 multiplier = 512 tích vô hướng.
  \- 52 chu kỳ fetch/compute/drain + 64 chu kỳ truyền = 116 chu kỳ nếu
    result_ready luôn bằng 1; không tính thời gian nạp input.
  \- Mỗi bank C có 32 lượt đọc cho compute, 32 lần ghi, 4 lượt đọc output.

Lưu ý tradeoff: partial sum giờ có chuyển động dữ liệu nội bộ M9K thêm
512 lần đọc + 512 lần ghi mỗi ma trận. Lợi ích là giảm logic, không phải
giảm mọi loại data movement. Data reuse và số lần đọc A/B giữ nguyên.

4. Lưu A/B và multicast giữ nguyên

DATA_W=16 mặc định, ACC_W=35. A/B signed, không cắt bớt độ chính xác C.
G33 phụ trách C[6,6], C[6,7], C[7,6], C[7,7]. 15 grid còn lại có multstyle
"dsp"; G33 có multstyle "logic". Phải kiểm tra ánh xạ sau tổng hợp.

A bank i, word k = {A[2*i+1][k], A[2*i][k]}.
B bank j, word k = {B[k][2*j+1], B[k][2*j]}.
Một tile 2x2 nằm trong hai word liên tiếp ở địa chỉ 2*t và 2*t+1.
Tile A multicast theo hàng grid, tile B multicast theo cột grid.

Mỗi lần chạy đọc A/B đúng 64 word 32bit = 128 phần tử signed16, tức mỗi
phần tử A/B đúng một lần từ input RAM. Con số này không bao gồm RAM C.
Nạp input vẫn một phần tử/chu kỳ; byte enable giữ nguyên nửa word còn lại.

5. Giao diện và reset

Giao diện top giữ nguyên:
  clk, rst: reset đồng bộ active-high.
  load_valid/load_ready: ghi tại cạnh lên nếu cả hai bằng 1.
  load_matrix: 0=A, 1=B; load_addr=row*8+col; load_data signed16 mặc định.
  start/start_ready: bắt đầu khi cả hai bằng 1, sau khi đủ A/B.
  busy: kéo dài qua giai đoạn xuất kết quả.
  result_valid/result_ready: nhận một ô C tại cạnh lên khi cả hai bằng 1.
  result_addr: 0..63 row-major; result_data signed35 mặc định.
  done: xung một chu kỳ sau cạnh nhận kết quả cuối.

Load chỉ nhận khi idle; load có ưu tiên nếu trùng start. Có thể chạy lại
input đã nạp hoặc sửa riêng từng phần tử rồi chạy lại. Reset hủy tác vụ
và làm mất trạng thái "đã nạp đủ", phải nạp lại toàn bộ A/B sau reset.

KHÁC BẢN TRƯỚC: không reset các partial sum C trong RAM. Chúng được ghi
đè ở k=0 của từng lần chạy, trước mọi phép cộng hoặc output dùng giá trị
đó. Không reset RAM và output register giúp suy luận M9K. Khi result_valid=0,
result_data không có ý nghĩa và có thể là X trong mô phỏng.

6. Kiểm tra đã thực hiện

Icarus Verilog 14.0 (devel), SystemVerilog 2012, -Wall:
  \- 124/124 phép nhân ma trận ở DATA_W=16, ACC_W=35.
  \- 124/124 ở DATA_W=8, ACC_W=19 (kiểm tra tính tham số).
  \- Golden model signed64; kiểm tra từng partial sum của cả 64 ô.
  \- Zero, identity, min/max, mixed signs, isolate từng k, isolate G33,
    100 ma trận ngẫu nhiên có seed; update từng packed lane.
  \- Reset giữa compute/output; reuse không reload; start khi thiếu input;
    start/load khi busy; backpressure ngẫu nhiên và giữ output đầu/cuối.
  \- 16 chunk_done đồng bộ, mỗi A/B input đọc đúng một lần.
  \- Không collision RAM C; không dùng partial sum trước khi khởi tạo;
    mỗi grid có đúng 32 compute reads, 32 writes, 4 output reads/run.
  \- 116 chu kỳ ở tất cả trường hợp không stall.

Log: test-results-16bit.txt và test-results-8bit.txt.
Chạy trên Windows từ thư mục giải nén:
  .\run_sim.ps1 -Wave
  .\run_sim.ps1 -DataWidth 8

Chạy trên Linux nếu có Icarus Verilog:
  mkdir -p build
  iverilog -g2012 -Wall -s tb_matmul8x8_15dsp_1logic -o build/sim.vvp rtl/*.sv tb/tb_matmul8x8_15dsp_1logic.sv
  vvp build/sim.vvp
  vvp build/sim.vvp +vcd

Archive không chứa simulator/build; waveform được tạo lại khi chạy.

Chạy testbench trong Quartus UI với Questa:
  1. Mở quartus/matmul8x8_15dsp_1logic.qpf.
  2. Chọn Tools > Run Simulation Tool > RTL Simulation.
  3. Tìm "ALL PASS" trong Questa Transcript.
QSF chọn simulation/questa/run_matmul8x8_15dsp_1logic_tb.do làm runner.
Runner dùng vlog để biên dịch tb/tb_matmul8x8_15dsp_1logic.sv rồi chạy
work.tb_matmul8x8_15dsp_1logic. Không chọn file .sv làm Tcl Run Script và
không đổi top tổng hợp matmul8x8_15dsp_1logic thành tên testbench.

7. Những gì chưa được xác nhận

Chưa có Quartus trong môi trường này: chưa xác nhận fit, LE/LAB, số M9K,
DSP mapping hay Fmax của BRAM_ACC. Không được dùng clock 10ns trong testbench
để kết luận phần cứng đạt 100MHz.

QPF đính kèm phục vụ kiểm tra core và tài nguyên, chưa có SDC và pin của
board. Cần ràng buộc clock/IO đúng hệ thống và chạy TimeQuest trước khi
kết luận timing đạt. Các cảnh báo thiếu SDC/pin khác với lỗi thiếu LAB.
Cảnh báo 10230 do LAST_ISSUE đã được sửa thành hằng 3'd7 đúng độ rộng.
Thông báo 14896 về Advanced Physical Optimization không phải lỗi Fitter.

Nguồn kỹ thuật:
  Cyclone IV product table (EP4CE6: 30 M9K):
    https\://cdrdv2-public.intel.com/714186/cyclone-iv-product-table.pdf
  Cyclone IV handbook (M9K simple dual-port hỗ trợ 32/36 bit):
    https\://cdrdv2-public.intel.com/653974/cyclone4-handbook.pdf
  Quartus Standard Design Compilation (multstyle, no_rw_check):
    https\://www.intel.com/programmable/technical-pdfs/683283.pdf
__MATMUL_FILE_005__
chmod 664 -- reference/README.txt

cat > reference/run_sim.ps1 <<'__MATMUL_FILE_006__'
param(
    [string]$Iverilog = '',
    [string]$Vvp = '',
    [ValidateSet(8, 16)]
    [int]$DataWidth = 16,
    [switch]$Wave
)
$ErrorActionPreference = 'Stop'
Push-Location $PSScriptRoot
try {
    if (-not $Iverilog) {
        $installedCompiler = Get-Command iverilog -ErrorAction SilentlyContinue
        if ($installedCompiler) {
            $Iverilog = $installedCompiler.Source
        } else {
            # Optional local fallbacks used to verify this project. The
            # source archive itself does not redistribute the simulator.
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
    if (-not $Iverilog) {
        throw 'Icarus Verilog not found. Pass -Iverilog and -Vvp, or add them to PATH.'
    }
    if (-not $Vvp) {
        $compilerLocation = (Get-Command $Iverilog -ErrorAction Stop).Source
        $runtimeName = if ($compilerLocation.EndsWith('.exe')) { 'vvp.exe' } else { 'vvp' }
        $Vvp = Join-Path (Split-Path $compilerLocation -Parent) $runtimeName
    }
    New-Item -ItemType Directory -Path 'build' -Force | Out-Null
    $simFile = "build/matmul8x8_15dsp_1logic_dw$DataWidth.vvp"
    $compilerArgs = @('-g2012', '-Wall', '-s', 'tb_matmul8x8_15dsp_1logic',
        "-Ptb_matmul8x8_15dsp_1logic.DATA_W=$DataWidth", '-o', $simFile,
        'rtl/tiled_bram_bank.sv', 'rtl/grid_accum_bram.sv', 'rtl/pe_grid2x2_1mac_mixed.sv',
        'rtl/matmul8x8_15dsp_1logic.sv', 'tb/tb_matmul8x8_15dsp_1logic.sv')
    # Some portable Windows builds retain a build-machine library prefix.
    $compilerPath = (Get-Command $Iverilog -ErrorAction Stop).Source
    $compilerRoot = Split-Path (Split-Path $compilerPath -Parent) -Parent
    $ivlDir = Join-Path $compilerRoot 'lib/ivl'
    if (Test-Path -LiteralPath (Join-Path $ivlDir 'ivl.exe')) {
        # A relative prefix also avoids an Icarus Windows helper-launch bug
        # when the absolute installation path contains spaces.
        $ivlPrefix = Resolve-Path -LiteralPath $ivlDir -Relative
        $compilerArgs = @('-B', $ivlPrefix) + $compilerArgs
    }
    & $Iverilog @compilerArgs
    if ($LASTEXITCODE -ne 0) { throw 'SystemVerilog compilation failed.' }
    $simArgs = @($simFile)
    if ($Wave) { $simArgs += '+vcd' }
    & $Vvp @simArgs
    if ($LASTEXITCODE -ne 0) { throw 'Simulation failed.' }
} finally {
    Pop-Location
}
__MATMUL_FILE_006__
chmod 664 -- reference/run_sim.ps1

cat > rtl/accelerator/grid_accum_bram.sv <<'__MATMUL_FILE_007__'
`timescale 1ns/1ps
`default_nettype none

// Four partial sums for ONE grid, stored in one M9K at ACC_W=35.
// Simple dual-port: one synchronous read and one write per clock.
// The schedule NEVER reads and writes the same address on the same edge.
// no_rw_check prevents requiring emulation of a collision we never use.
// No RAM/output reset: first_step overwrites every destination at k=0.
module grid_accum_bram #(
    parameter integer ACC_W = 35
) (
    input  wire                     clk,
    input  wire                     rd_en,
    input  wire [1:0]               rd_addr,
    output logic signed [ACC_W-1:0] rd_data,
    input  wire                     wr_en,
    input  wire [1:0]               wr_addr,
    input  wire signed [ACC_W-1:0]  wr_data
);
    (* ramstyle = "M9K, no_rw_check" *) logic signed [ACC_W-1:0] mem [0:3];

    always_ff @(posedge clk) begin
        if (wr_en)
            mem[wr_addr] <= wr_data;
        if (rd_en)
            rd_data <= mem[rd_addr];
    end
endmodule

`default_nettype wire
__MATMUL_FILE_007__
chmod 664 -- rtl/accelerator/grid_accum_bram.sv

cat > rtl/accelerator/matmul8x8_15dsp_1logic.sv <<'__MATMUL_FILE_008__'
`timescale 1ns/1ps
`default_nettype none

// C[8][8] = A[8][8] * B[8][8]. All 16 output tiles run concurrently.
// Each physical grid owns one 2x2 C tile and ONE shared multiplier/adder.
// G00..G32 prefer hard multipliers; G33 uses logic (15 hard + 1 soft intent).
// A tiles multicast across grid rows; B tiles multicast down grid columns.
// Revision BRAM_ACC: 64 partial sums live in 16 additional M9K banks.
// Target: 8 input M9Ks + 16 accumulator M9Ks = 24 of EP4CE6's 30 M9Ks.
// Default input banks: 8 x 32 bits; each 2x2 tile occupies TWO addresses.
// Output is a 16-to-1 RAM-output mux instead of a 64-to-1 register mux.
// Confirm actual mapping, LE usage and timing in Quartus for EP4CE6E22C8.
module matmul8x8_15dsp_1logic #(
    parameter integer DATA_W = 16,
    parameter integer ACC_W  = 2*DATA_W + 3
) (
    input  wire                       clk,
    input  wire                       rst,
    input  wire                       load_valid,
    output wire                       load_ready,
    input  wire                       load_matrix, // 0=A, 1=B
    input  wire [5:0]                 load_addr,   // row*8+column
    input  wire signed [DATA_W-1:0]   load_data,
    input  wire                       start,
    output wire                       start_ready,
    output wire                       busy,
    output logic                      done,
    output wire                       result_valid,
    input  wire                       result_ready,
    output wire [5:0]                 result_addr, // ordered 0..63
    output wire signed [ACC_W-1:0]    result_data
);
    typedef enum logic [2:0] {
        IDLE, FETCH0, FETCH1, CAPTURE1, ISSUE, DRAIN, WRITE_C
    } state_t;
    state_t state;
    logic [63:0] loaded_a, loaded_b;
    logic [1:0] k_tile;
    logic [5:0] out_index;
    localparam integer STEPS_PER_K = 4;
    localparam logic [2:0] LAST_ISSUE = 3'd7;
    logic [2:0] issue_index;
    wire wr_fire, wr_a, wr_b;
    wire ram_rd_en, issue, phase, first_step, last_step;
    wire [2:0] read_k;

    wire [2*DATA_W-1:0] qa [0:3]; // low=even row, high=odd row
    wire [2*DATA_W-1:0] qb [0:3]; // low=even col, high=odd col
    // Only ONE copy per input tile, shared by four grids.
    // tile_a[row][phase]: 4 tiles * 4 elements = 16 registers.
    // tile_b[column][phase]: likewise 16 registers.
    logic signed [DATA_W-1:0] tile_a [0:7][0:1];
    logic signed [DATA_W-1:0] tile_b [0:7][0:1];
    wire signed [DATA_W-1:0] a_bus [0:7];
    wire signed [DATA_W-1:0] b_bus [0:7];
    wire [15:0] grid_done;
    wire signed [ACC_W-1:0] grid_result [0:15];
    wire result_prefetch;
    wire [5:0] prefetch_addr;
    wire [3:0] prefetch_grid, output_grid;
    wire [1:0] prefetch_dest;

    // synthesis translate_off
    initial begin
        if (DATA_W < 8 || DATA_W%8 != 0)
            $fatal(1, "Packed BRAM requires byte-aligned DATA_W, e.g. 8 or 16");
        if (ACC_W < 2*DATA_W + 3)
            $fatal(1, "8x8 signed accumulation requires ACC_W >= 2*DATA_W+3");
    end
    // synthesis translate_on

    assign load_ready = !rst && (state == IDLE);
    // Input load wins if requested at the same time as start.
    assign start_ready = !rst && (state == IDLE) &&
                         (&loaded_a) && (&loaded_b) && !load_valid;
    assign busy = (state != IDLE);
    assign wr_fire = load_valid && load_ready;
    assign wr_a = wr_fire && !load_matrix;
    assign wr_b = wr_fire &&  load_matrix;
    assign ram_rd_en = !rst && ((state == FETCH0) || (state == FETCH1));
    assign read_k = {k_tile, (state == FETCH1)};
    assign issue = !rst && (state == ISSUE);
    assign phase = issue_index[2];
    // This stays high for all four destinations at k=0.
    assign first_step = (k_tile == 2'd0) && !phase;
    assign last_step = (issue_index == LAST_ISSUE);

    // Read C[0] on the final DRAIN edge, after the last RAM write completed.
    // Thereafter fetch the NEXT scalar only when the current one is accepted.
    // A stalled output causes no new read: RAM output/address remain stable.
    assign result_prefetch = !rst &&
        (((state == DRAIN) && (k_tile == 2'd3) && (&grid_done)) ||
         ((state == WRITE_C) && result_ready && (out_index != 6'd63)));
    assign prefetch_addr = (state == WRITE_C) ? out_index + 6'd1 : 6'd0;
    assign prefetch_grid = {prefetch_addr[5:4], prefetch_addr[2:1]};
    assign prefetch_dest = {prefetch_addr[3], prefetch_addr[0]};
    assign output_grid = {out_index[5:4], out_index[2:1]};

    // Four A banks, one per pair of rows. A tile is packed by COLUMN:
    //   mem[2*t]   = {A[2*i+1][2*t],   A[2*i][2*t]}.
    //   mem[2*t+1] = {A[2*i+1][2*t+1], A[2*i][2*t+1]}.
    // Four B banks, one per pair of columns. B tile is packed by ROW:
    //   mem[2*t]   = {B[2*t][2*j+1],   B[2*t][2*j]}.
    //   mem[2*t+1] = {B[2*t+1][2*j+1], B[2*t+1][2*j]}.
    // Eight bank reads per scalar k return 16 elements, shared by all grids.
    genvar bank, bus_index, grid_row, grid_col;
    generate
        for (bank = 0; bank < 4; bank = bank + 1) begin : g_banks
            tiled_bram_bank #(.DATA_W(DATA_W), .ADDR_W(3)) u_a (
                .clk(clk), .wr_en(wr_a && load_addr[5:4] == bank),
                .wr_lane(load_addr[3]),
                .wr_addr(load_addr[2:0]), .wr_data(load_data),
                .rd_en(ram_rd_en), .rd_addr(read_k), .rd_data(qa[bank])
            );
            tiled_bram_bank #(.DATA_W(DATA_W), .ADDR_W(3)) u_b (
                .clk(clk), .wr_en(wr_b && load_addr[2:1] == bank),
                .wr_lane(load_addr[0]),
                .wr_addr(load_addr[5:3]), .wr_data(load_data),
                .rd_en(ram_rd_en), .rd_addr(read_k), .rd_data(qb[bank])
            );
        end
        for (bus_index = 0; bus_index < 8; bus_index = bus_index + 1) begin : g_bus
            assign a_bus[bus_index] = tile_a[bus_index][phase];
            assign b_bus[bus_index] = tile_b[bus_index][phase];
        end

        for (grid_row = 0; grid_row < 4; grid_row = grid_row + 1) begin : g_grid_row
            for (grid_col = 0; grid_col < 4; grid_col = grid_col + 1) begin : g_grid_col
                // All grid_col values share the same A pair for this row.
                // All grid_row values share the same B pair for this column.
                // Only G33 owns a logic multiplier. Keep identical latency
                // because the controller waits for all chunk_done together.
                pe_grid2x2_1mac_mixed #(
                    .DATA_W(DATA_W), .ACC_W(ACC_W),
                    .USE_LOGIC_MULT((grid_row == 3) && (grid_col == 3))
                ) u_grid (
                    .clk(clk), .rst(rst), .step_valid(issue),
                    .first_step(first_step), .last_step(last_step),
                    .dest(issue_index[1:0]),
                    .a0(a_bus[2*grid_row]), .a1(a_bus[2*grid_row+1]),
                    .b0(b_bus[2*grid_col]), .b1(b_bus[2*grid_col+1]),
                    .readout_valid(result_prefetch &&
                                   prefetch_grid == 4*grid_row+grid_col),
                    .readout_dest(prefetch_dest),
                    .readout_data(grid_result[4*grid_row+grid_col]),
                    .chunk_done(grid_done[4*grid_row+grid_col])
                );
            end
        end
    endgenerate

    // Accumulator RAM is read-only during output. Stream in row-major order.
    assign result_valid = !rst && (state == WRITE_C);
    assign result_addr = out_index;
    assign result_data = grid_result[output_grid];

    always_ff @(posedge clk) begin
        if (rst) begin
            loaded_a <= '0;
            loaded_b <= '0;
        end else if (wr_fire) begin
            if (load_matrix)
                loaded_b[load_addr] <= 1'b1;
            else
                loaded_a[load_addr] <= 1'b1;
        end
    end

    integer n;
    always_ff @(posedge clk) begin
        // Each read has one synchronous RAM cycle before buffer capture.
        if (!rst && state == FETCH1) begin
            for (n = 0; n < 4; n = n + 1) begin
                tile_a[2*n][0]   <= $signed(qa[n][DATA_W-1:0]);
                tile_a[2*n+1][0] <= $signed(qa[n][2*DATA_W-1:DATA_W]);
                tile_b[2*n][0]   <= $signed(qb[n][DATA_W-1:0]);
                tile_b[2*n+1][0] <= $signed(qb[n][2*DATA_W-1:DATA_W]);
            end
        end
        if (!rst && state == CAPTURE1) begin
            for (n = 0; n < 4; n = n + 1) begin
                tile_a[2*n][1]   <= $signed(qa[n][DATA_W-1:0]);
                tile_a[2*n+1][1] <= $signed(qa[n][2*DATA_W-1:DATA_W]);
                tile_b[2*n][1]   <= $signed(qb[n][DATA_W-1:0]);
                tile_b[2*n+1][1] <= $signed(qb[n][2*DATA_W-1:DATA_W]);
            end
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            k_tile <= 2'd0;
            out_index <= 6'd0;
            issue_index <= 3'd0;
            done <= 1'b0;
        end else begin
            done <= 1'b0;
            case (state)
                IDLE: if (start && start_ready) begin
                    k_tile <= 2'd0;
                    out_index <= 6'd0;
                    issue_index <= 3'd0;
                    state <= FETCH0;
                end
                FETCH0:   state <= FETCH1;
                FETCH1:   state <= CAPTURE1;
                CAPTURE1: begin
                    issue_index <= 3'd0;
                    state <= ISSUE;
                end
                ISSUE: begin
                    if (last_step)
                        state <= DRAIN;
                    else
                        issue_index <= issue_index + 3'd1;
                end
                DRAIN: if (&grid_done) begin
                    if (k_tile != 2'd3) begin
                        k_tile <= k_tile + 2'd1;
                        state <= FETCH0;
                    end else begin
                        out_index <= 6'd0;
                        state <= WRITE_C;
                    end
                end
                WRITE_C: if (result_ready) begin
                    if (out_index == 6'd63) begin
                        state <= IDLE;
                        done <= 1'b1;
                    end else begin
                        out_index <= out_index + 6'd1;
                    end
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule

`default_nettype wire
__MATMUL_FILE_008__
chmod 664 -- rtl/accelerator/matmul8x8_15dsp_1logic.sv

cat > rtl/accelerator/matmul8x8_top.sv <<'__MATMUL_FILE_009__'
`timescale 1ns/1ps
`default_nettype none
// Tile-interface adapter. It changes loading only; native compute RTL is intact.
// Each accepted 4x4 tile is serialized to sixteen native scalar writes.
module matmul8x8_top #(
    parameter integer ELEM_W=16, ACC_W=2*ELEM_W+3
)(
    input wire clk,rst,
    input wire load_valid, output wire load_ready,
    input wire load_matrix, input wire [1:0] load_tile_id,
    input wire [16*ELEM_W-1:0] load_tile_data,
    input wire start, output wire start_ready,busy,done,
    output wire result_valid, input wire result_ready,
    output wire [5:0] result_addr,
    output wire signed [ACC_W-1:0] result_data
);
    reg pending;
    reg matrix_buf;
    reg [1:0] tile_buf;
    reg [3:0] element;
    reg [16*ELEM_W-1:0] payload;
    wire native_load_ready,native_start_ready,native_busy;
    assign load_ready=!rst && !pending && native_load_ready;
    assign start_ready=!rst && !pending && !load_valid && native_start_ready;
    assign busy=!rst && (pending || native_busy);
    always @(posedge clk) begin
        if(rst) begin pending<=0; element<=0; end
        else if(load_valid && load_ready) begin
            pending<=1; element<=0; matrix_buf<=load_matrix;
            tile_buf<=load_tile_id; payload<=load_tile_data;
        end else if(pending && native_load_ready) begin
            if(element==15) pending<=0;
            else element<=element+1'b1;
        end
    end
    matmul8x8_15dsp_1logic #(.DATA_W(ELEM_W),.ACC_W(ACC_W)) native (
        .clk(clk),.rst(rst),
        .load_valid(pending && !rst),.load_ready(native_load_ready),
        .load_matrix(matrix_buf),
        .load_addr({tile_buf[1],element[3:2],tile_buf[0],element[1:0]}),
        .load_data(payload[element*ELEM_W +: ELEM_W]),
        .start(start && start_ready),.start_ready(native_start_ready),
        .busy(native_busy),.done(done),
        .result_valid(result_valid),.result_ready(result_ready),
        .result_addr(result_addr),.result_data(result_data)
    );
endmodule
`default_nettype wire
__MATMUL_FILE_009__
chmod 664 -- rtl/accelerator/matmul8x8_top.sv

cat > rtl/accelerator/pe_grid2x2_1mac_mixed.sv <<'__MATMUL_FILE_010__'
`timescale 1ns/1ps
`default_nettype none

// One multiplier/adder shared by FOUR partial sums stored in one M9K.
// For each scalar k, issue dest=0,1,2,3 (C00,C01,C10,C11).
// first_step must be high for ALL FOUR destinations at the first k.
// Stage 1 registers product/destination AND synchronously reads old C.
// Stage 2 adds old C to product and writes that destination to RAM.
// USE_LOGIC_MULT selects a synthesis implementation, NOT extra latency.
// Both branches retain exactly the same product register and RAM schedule.
module pe_grid2x2_1mac_mixed #(
    parameter integer DATA_W = 16,
    parameter integer ACC_W  = 2*DATA_W + 3,
    parameter bit USE_LOGIC_MULT = 1'b0
) (
    input  wire                       clk,
    input  wire                       rst,
    input  wire                       step_valid,
    input  wire                       first_step,
    input  wire                       last_step,
    input  wire [1:0]                 dest,
    input  wire signed [DATA_W-1:0]   a0, a1, b0, b1,
    input  wire                       readout_valid,
    input  wire [1:0]                 readout_dest,
    output wire signed [ACC_W-1:0]    readout_data,
    output logic                      chunk_done
);
    localparam integer PROD_W = 2*DATA_W;
    wire signed [DATA_W-1:0] a_selected = dest[1] ? a1 : a0;
    wire signed [DATA_W-1:0] b_selected = dest[0] ? b1 : b0;
    wire signed [PROD_W-1:0] product_comb;
    logic signed [PROD_W-1:0] product;
    wire signed [ACC_W-1:0] acc_q, acc_next;
    wire signed [ACC_W-1:0] extended_product;
    logic product_valid, product_first, product_last;
    logic [1:0] product_dest;
    wire acc_rd_en = !rst && (step_valid || readout_valid);
    wire [1:0] acc_rd_addr = step_valid ? dest : readout_dest;
    wire acc_wr_en = !rst && product_valid;

    // Quartus applies multstyle to the multiplication directly assigned to
    // the attributed variable. Literal attributes avoid string parameters.
    // "dsp" expresses a mapping preference; inspect the synthesis report.
    generate
        if (USE_LOGIC_MULT) begin : g_logic
            (* multstyle = "logic" *) wire signed [PROD_W-1:0] mult_result;
            assign mult_result = a_selected * b_selected;
            assign product_comb = mult_result;
        end else begin : g_dsp
            (* multstyle = "dsp" *) wire signed [PROD_W-1:0] mult_result;
            assign mult_result = a_selected * b_selected;
            assign product_comb = mult_result;
        end
    endgenerate

    assign extended_product = {{(ACC_W-PROD_W){product[PROD_W-1]}}, product};
    assign acc_next = product_first ? extended_product : acc_q + extended_product;
    assign readout_data = acc_q;

    grid_accum_bram #(.ACC_W(ACC_W)) u_accum (
        .clk(clk), .rd_en(acc_rd_en), .rd_addr(acc_rd_addr), .rd_data(acc_q),
        .wr_en(acc_wr_en), .wr_addr(product_dest), .wr_data(acc_next)
    );

    always_ff @(posedge clk) begin
        if (step_valid && !rst)
            product <= product_comb;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            product_valid <= 1'b0;
            product_first <= 1'b0;
            product_last <= 1'b0;
            product_dest <= 2'd0;
            chunk_done <= 1'b0;
        end else begin
            product_valid <= step_valid;
            chunk_done <= product_valid && product_last;
            if (step_valid) begin
                product_dest <= dest;
                product_first <= first_step;
                product_last <= last_step;
            end
        end
    end
endmodule

`default_nettype wire
__MATMUL_FILE_010__
chmod 664 -- rtl/accelerator/pe_grid2x2_1mac_mixed.sv

cat > rtl/accelerator/tiled_bram_bank.sv <<'__MATMUL_FILE_011__'
`timescale 1ns/1ps
`default_nettype none

// One packed word contains TWO signed DATA_W-bit elements.
// A 2x2 tile occupies words 2*t and 2*t+1, not a separate RAM block.
// Default: 8 words x 32 bits, four tiles in one logical bank.
// Scalar writes update only one element via byte enables. No read-modify-write.
// Packed byte lanes follow the Quartus Standard RAM inference template.
module tiled_bram_bank #(
    parameter integer DATA_W = 16, // byte-aligned; validated at 8 and 16
    parameter integer ADDR_W = 3
) (
    input  wire                         clk,
    input  wire                         wr_en,
    input  wire [ADDR_W-1:0]            wr_addr,
    input  wire                         wr_lane, // 0=low element, 1=high
    input  wire signed [DATA_W-1:0]     wr_data,
    input  wire                         rd_en,
    input  wire [ADDR_W-1:0]            rd_addr,
    output logic [2*DATA_W-1:0]         rd_data
);
    localparam integer BYTES_PER_ELEMENT = DATA_W/8;
    localparam integer BYTES_PER_WORD = 2*BYTES_PER_ELEMENT;
    wire [2*DATA_W-1:0] wr_word;
    wire [BYTES_PER_WORD-1:0] wr_byte_en;

    // Duplicate the scalar onto both lanes; enables select which is written.
    assign wr_word = {wr_data, wr_data};
    assign wr_byte_en = wr_lane ?
        {{BYTES_PER_ELEMENT{1'b1}}, {BYTES_PER_ELEMENT{1'b0}}} :
        {{BYTES_PER_ELEMENT{1'b0}}, {BYTES_PER_ELEMENT{1'b1}}};

    (* ramstyle = "M9K" *) logic [BYTES_PER_WORD-1:0][7:0] mem [0:(1<<ADDR_W)-1];

    // synthesis translate_off
    initial begin
        if (DATA_W < 8 || DATA_W%8 != 0)
            $fatal(1, "tiled_bram_bank needs a positive whole-byte DATA_W");
    end
    // synthesis translate_on

    integer byte_index;
    always_ff @(posedge clk) begin
        if (wr_en) begin
            for (byte_index = 0; byte_index < BYTES_PER_WORD; byte_index = byte_index + 1)
                if (wr_byte_en[byte_index])
                    mem[wr_addr][byte_index] <= wr_word[8*byte_index +: 8];
        end
        if (rd_en)
            rd_data <= mem[rd_addr];
    end
    // No reset on RAM or its data register. The top's load masks and FSM
    // prevent uninitialized reads and separate loading from computation.
endmodule

`default_nettype wire
__MATMUL_FILE_011__
chmod 664 -- rtl/accelerator/tiled_bram_bank.sv

cat > rtl/matmul.sv <<'__MATMUL_FILE_012__'
`timescale 1ns/1ps
module matmul (
    input  wire       clk_50mhz,
    input  wire       reset_n,
    input  wire       dip1_n,
    input  wire       dip2_n,
    input  wire       dip3_n,
    input  wire       uart_rx,
    output wire       uart_tx,
    output wire [3:0] led_n,
    output wire [3:0] digit_n,
    output wire [7:0] seg_n
);
    // Assert immediately; release only through the two clocked stages.
    (* preserve *) reg reset_meta = 1'b0;
    (* preserve *) reg reset_sync = 1'b0;
    always @(posedge clk_50mhz or negedge reset_n) begin
        if (!reset_n) begin
            reset_meta <= 1'b0;
            reset_sync <= 1'b0;
        end else begin
            reset_meta <= 1'b1;
            reset_sync <= reset_meta;
        end
    end

    (* preserve *) reg [2:0] dip_meta;
    (* preserve *) reg [2:0] dip_sync;
    always @(posedge clk_50mhz or negedge reset_sync) begin
        if (!reset_sync) begin
            dip_meta <= 3'b111;
            dip_sync <= 3'b111;
        end else begin
            dip_meta <= {dip3_n, dip2_n, dip1_n};
            dip_sync <= dip_meta;
        end
    end

    reg [19:0] debounce_count;
    reg [2:0] dip_stable;
    reg [2:0] dip_candidate;
    always @(posedge clk_50mhz or negedge reset_sync) begin
        if (!reset_sync) begin
            debounce_count <= 20'd0;
            dip_stable <= 3'b111;
            dip_candidate <= 3'b111;
        end else if (dip_sync != dip_candidate) begin
            dip_candidate <= dip_sync;
            debounce_count <= 20'd0;
        end else if (dip_candidate == dip_stable) begin
            debounce_count <= 20'd0;
        end else if (debounce_count == 20'd999999) begin
            debounce_count <= 20'd0;
            dip_stable <= dip_candidate;
        end else begin
            debounce_count <= debounce_count + 1'b1;
        end
    end

    wire tx_busy;
    localparam [1:0] MODE_IDLE = 2'd0, MODE_TX = 2'd1,
                     MODE_RX = 2'd2, MODE_MATRIX = 2'd3;
    // A higher DIP number takes priority; only one UART sender is enabled.
    wire [1:0] requested_mode = !dip_stable[2] ? MODE_MATRIX :
                                !dip_stable[1] ? MODE_RX :
                                !dip_stable[0] ? MODE_TX : MODE_IDLE;
    reg [1:0] mode;
    // Finish the current stop bit before changing mode.
    always @(posedge clk_50mhz or negedge reset_sync) begin
        if (!reset_sync)
            mode <= MODE_IDLE;
        else if (!tx_busy)
            mode <= requested_mode;
    end
    wire mode_rx = (mode == MODE_RX);
    wire mode_matrix = (mode == MODE_MATRIX);
    wire [7:0] matrix_tx_data;
    wire matrix_tx_valid;
    wire matrix_tx_ready = mode_matrix && requested_mode == MODE_MATRIX && !tx_busy;

    // {PIN_84, PIN_85, PIN_86, PIN_87}; 0 lights a small onboard LED.
    assign led_n = !reset_sync ? 4'b1111 :
                   mode == MODE_TX ? 4'b1110 :
                   mode_rx ? 4'b1101 :
                   mode_matrix ? 4'b1011 : 4'b1111;

    uart_tx u_tx (
        .clk(clk_50mhz),
        .reset_n(reset_sync),
        .enable((mode == MODE_TX && requested_mode == MODE_TX) ||
                (mode_matrix && requested_mode == MODE_MATRIX && matrix_tx_valid)),
        .data(mode_matrix ? matrix_tx_data : 8'h41),
        .tx(uart_tx),
        .busy(tx_busy)
    );

    wire [7:0] rx_data;
    wire rx_valid;
    uart_rx u_rx (
        .clk(clk_50mhz),
        .reset_n(reset_sync),
        .rx_enable(mode_rx || mode_matrix),
        .rx(uart_rx),
        .data(rx_data),
        .valid(rx_valid)
    );

    matrix_uart u_matrix (
        .clk(clk_50mhz),
        .reset_n(reset_sync),
        .enable(mode_matrix),
        .rx_data(rx_data),
        .rx_valid(rx_valid),
        .tx_data(matrix_tx_data),
        .tx_valid(matrix_tx_valid),
        .tx_ready(matrix_tx_ready)
    );

    reg [3:0] digit;
    always @(posedge clk_50mhz or negedge reset_sync) begin
        if (!reset_sync) begin
            digit <= 4'd0;
        end else if (!mode_rx) begin
            digit <= 4'd0;
        end else if (rx_valid) begin
            if (rx_data >= 8'h30 && rx_data <= 8'h39) begin
                digit <= rx_data[3:0];
            end else if (rx_data == 8'h08 || rx_data == 8'h7f) begin
                digit <= 4'd0;
            end
        end
    end

    sevenseg_scan u_display (
        .clk(clk_50mhz),
        .reset_n(reset_sync),
        .enable(mode_rx),
        .digit(digit),
        .digit_n(digit_n),
        .seg_n(seg_n)
    );
endmodule
__MATMUL_FILE_012__
chmod 664 -- rtl/matmul.sv

cat > rtl/matrix_uart.sv <<'__MATMUL_FILE_013__'
`timescale 1ns/1ps
module matrix_uart (
    input  wire       clk,
    input  wire       reset_n,
    input  wire       enable,
    input  wire [7:0] rx_data,
    input  wire       rx_valid,
    output reg  [7:0] tx_data,
    output reg        tx_valid,
    input  wire       tx_ready
);
    localparam [4:0] MESSAGE = 5'd0, WAIT_M = 5'd1,
                     DIM_M = 5'd2, DIM_K = 5'd3, DIM_N = 5'd4,
                     LOAD_A = 5'd5, LOAD_B = 5'd6,
                     TILE_READ = 5'd7, TILE_PACK = 5'd8, TILE_LOAD = 5'd9,
                     HEADER = 5'd10, READ_RESULT = 5'd11, CONVERT_START = 5'd12,
                     CONVERT = 5'd13, SIGN = 5'd14, DIGITS = 5'd15,
                     SEPARATOR = 5'd16, LINE_FEED = 5'd17,
                     CORE_START = 5'd18, CORE_WAIT = 5'd19;
    localparam [55:0] READY_TEXT = {"READY", 8'h0d, 8'h0a};
    localparam [95:0] ERROR_TEXT = {"ERR", 8'h0d, 8'h0a, "READY", 8'h0d, 8'h0a};

    reg [4:0] state;
    reg error_message;
    reg [3:0] message_pos;
    reg [2:0] header_pos;
    reg [3:0] rows_m, inner_k, cols_n;
    reg [2:0] input_row, input_col;
    reg [15:0] magnitude;
    reg negative, token_active, token_digits;

    // Contents become valid only after all required elements have been written.
    (* ramstyle = "M9K" *) reg signed [15:0] matrix_a [0:63];
    (* ramstyle = "M9K" *) reg signed [15:0] matrix_b [0:63];
    (* ramstyle = "M9K" *) reg signed [34:0] matrix_c [0:63];
    reg load_matrix;
    reg [1:0] load_tile;
    reg [3:0] pack_element;
    reg [255:0] tile_data;
    reg [15:0] a_pack_q, b_pack_q;
    wire [2:0] pack_row = {load_tile[1], pack_element[3:2]};
    wire [2:0] pack_col = {load_tile[0], pack_element[1:0]};
    wire [5:0] pack_addr = {pack_row, pack_col};
    wire pack_in_range = load_matrix ? (pack_row < inner_k && pack_col < cols_n) :
                                      (pack_row < rows_m && pack_col < inner_k);
    wire core_load_ready, core_start_ready, core_done, core_result_valid;
    wire [5:0] core_result_addr;
    wire signed [34:0] core_result_data;

    reg [2:0] result_row, result_col;
    reg signed [34:0] result_value;
    reg result_negative;
    reg [34:0] binary_shift;
    reg [43:0] bcd;
    reg [43:0] bcd_adjusted;
    reg [5:0] conversion_left;
    reg [3:0] decimal_pos;
    reg leading_digit;
    integer nibble;

    wire is_digit = (rx_data >= 8'h30 && rx_data <= 8'h39);
    wire is_space = (rx_data == 8'h20 || rx_data == 8'h09 ||
                     rx_data == 8'h0d || rx_data == 8'h0a);
    wire is_m = (rx_data == 8'h4d || rx_data == 8'h6d);
    wire input_state = (state >= DIM_M && state <= LOAD_B);
    wire [3:0] rx_digit = rx_data[3:0];
    wire [15:0] token_value = negative ? (~magnitude + 16'd1) : magnitude;
    wire accept_token = reset_n && enable && rx_valid && is_space && token_active && token_digits;

    // Unreset synchronous RAM ports; FSM/valid signals protect every payload read.
    always @(posedge clk) begin
        if (accept_token && state == LOAD_A)
            matrix_a[{input_row, input_col}] <= token_value;
        if (accept_token && state == LOAD_B)
            matrix_b[{input_row, input_col}] <= token_value;
        if (reset_n && enable && state == TILE_READ && pack_in_range) begin
            if (load_matrix)
                b_pack_q <= matrix_b[pack_addr];
            else
                a_pack_q <= matrix_a[pack_addr];
        end
        if (reset_n && enable && state == CORE_WAIT && core_result_valid)
            matrix_c[core_result_addr] <= core_result_data;
        if (reset_n && enable && state == READ_RESULT)
            result_value <= matrix_c[{result_row, result_col}];
    end

    // Hold the accelerator reset until a complete new A/B pair is available.
    wire core_reset = !reset_n || !enable || input_state || state == MESSAGE || state == WAIT_M;
    matmul8x8_top #(.ELEM_W(16), .ACC_W(35)) u_accelerator (
        .clk(clk), .rst(core_reset),
        .load_valid(state == TILE_LOAD), .load_ready(core_load_ready),
        .load_matrix(load_matrix), .load_tile_id(load_tile), .load_tile_data(tile_data),
        .start(state == CORE_START), .start_ready(core_start_ready), .busy(), .done(core_done),
        .result_valid(core_result_valid), .result_ready(state == CORE_WAIT),
        .result_addr(core_result_addr), .result_data(core_result_data)
    );

    // Binary-to-BCD conversion takes 35 clock enables, without a divider.
    always @* begin
        bcd_adjusted = bcd;
        for (nibble = 0; nibble < 11; nibble = nibble + 1) begin
            if (bcd[nibble * 4 +: 4] >= 4'd5)
                bcd_adjusted[nibble * 4 +: 4] = bcd[nibble * 4 +: 4] + 4'd3;
        end
    end

    always @* begin
        tx_valid = 1'b0;
        tx_data = 8'd0;
        if (enable) begin
            case (state)
                MESSAGE: begin
                    tx_valid = 1'b1;
                    if (error_message)
                        tx_data = ERROR_TEXT[(11 - message_pos) * 8 +: 8];
                    else
                        tx_data = READY_TEXT[(6 - message_pos) * 8 +: 8];
                end
                HEADER: begin
                    tx_valid = 1'b1;
                    case (header_pos)
                        3'd0: tx_data = 8'h43;
                        3'd1: tx_data = 8'h20;
                        3'd2: tx_data = 8'h30 + rows_m;
                        3'd3: tx_data = 8'h20;
                        3'd4: tx_data = 8'h30 + cols_n;
                        3'd5: tx_data = 8'h0d;
                        default: tx_data = 8'h0a;
                    endcase
                end
                SIGN: begin
                    tx_valid = result_negative;
                    tx_data = 8'h2d;
                end
                DIGITS: begin
                    if (leading_digit || bcd[43:40] != 4'd0 || decimal_pos == 4'd0) begin
                        tx_valid = 1'b1;
                        tx_data = 8'h30 + bcd[43:40];
                    end
                end
                SEPARATOR: begin
                    tx_valid = 1'b1;
                    tx_data = (result_col == cols_n - 1'b1) ? 8'h0d : 8'h20;
                end
                LINE_FEED: begin
                    tx_valid = 1'b1;
                    tx_data = 8'h0a;
                end
                default: begin end
            endcase
        end
    end

    // shortcut: RX during compute/output is dropped; add a FIFO for queued requests.
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            state <= MESSAGE;
            error_message <= 1'b0;
            message_pos <= 4'd0;
            header_pos <= 3'd0;
            rows_m <= 4'd0;
            inner_k <= 4'd0;
            cols_n <= 4'd0;
            input_row <= 3'd0;
            input_col <= 3'd0;
            magnitude <= 16'd0;
            negative <= 1'b0;
            token_active <= 1'b0;
            token_digits <= 1'b0;
            load_matrix <= 1'b0;
            load_tile <= 2'd0;
            pack_element <= 4'd0;
            tile_data <= 256'd0;
            result_row <= 3'd0;
            result_col <= 3'd0;
            result_negative <= 1'b0;
            binary_shift <= 35'd0;
            bcd <= 44'd0;
            conversion_left <= 6'd0;
            decimal_pos <= 4'd0;
            leading_digit <= 1'b0;
        end else if (!enable) begin
            state <= MESSAGE;
            error_message <= 1'b0;
            message_pos <= 4'd0;
        end else if (rx_valid && is_m && (state == WAIT_M || input_state)) begin
            state <= DIM_M;
            rows_m <= 4'd0;
            inner_k <= 4'd0;
            cols_n <= 4'd0;
            input_row <= 3'd0;
            input_col <= 3'd0;
            magnitude <= 16'd0;
            negative <= 1'b0;
            token_active <= 1'b0;
            token_digits <= 1'b0;
        end else begin
            case (state)
                MESSAGE: begin
                    if (tx_ready) begin
                        if ((!error_message && message_pos == 4'd6) ||
                            (error_message && message_pos == 4'd11)) begin
                            state <= WAIT_M;
                            magnitude <= 16'd0;
                            negative <= 1'b0;
                            token_active <= 1'b0;
                            token_digits <= 1'b0;
                        end else begin
                            message_pos <= message_pos + 1'b1;
                        end
                    end
                end
                WAIT_M: begin end
                DIM_M, DIM_K, DIM_N, LOAD_A, LOAD_B: begin
                    if (rx_valid) begin
                        if (is_digit) begin
                            if (magnitude > 16'd3276 ||
                                (magnitude == 16'd3276 &&
                                 rx_digit > (negative ? 4'd8 : 4'd7))) begin
                                state <= MESSAGE;
                                error_message <= 1'b1;
                                message_pos <= 4'd0;
                            end else begin
                                magnitude <= (magnitude << 3) + (magnitude << 1) + rx_digit;
                                token_active <= 1'b1;
                                token_digits <= 1'b1;
                            end
                        end else if ((rx_data == 8'h2d || rx_data == 8'h2b) && !token_active) begin
                            negative <= (rx_data == 8'h2d);
                            token_active <= 1'b1;
                        end else if (is_space) begin
                            if (token_active) begin
                                magnitude <= 16'd0;
                                negative <= 1'b0;
                                token_active <= 1'b0;
                                token_digits <= 1'b0;
                                if (!token_digits ||
                                    (state <= DIM_N && (negative || magnitude < 16'd1 || magnitude > 16'd8))) begin
                                    state <= MESSAGE;
                                    error_message <= 1'b1;
                                    message_pos <= 4'd0;
                                end else begin
                                    case (state)
                                        DIM_M: begin
                                            rows_m <= magnitude[3:0];
                                            state <= DIM_K;
                                        end
                                        DIM_K: begin
                                            inner_k <= magnitude[3:0];
                                            state <= DIM_N;
                                        end
                                        DIM_N: begin
                                            cols_n <= magnitude[3:0];
                                            state <= LOAD_A;
                                        end
                                        LOAD_A: begin
                                            if (input_col == inner_k - 1'b1) begin
                                                input_col <= 3'd0;
                                                if (input_row == rows_m - 1'b1) begin
                                                    state <= LOAD_B;
                                                    input_row <= 3'd0;
                                                end else begin
                                                    input_row <= input_row + 1'b1;
                                                end
                                            end else begin
                                                input_col <= input_col + 1'b1;
                                            end
                                        end
                                        LOAD_B: begin
                                            if (input_col == cols_n - 1'b1) begin
                                                input_col <= 3'd0;
                                                if (input_row == inner_k - 1'b1) begin
                                                    load_matrix <= 1'b0;
                                                    load_tile <= 2'd0;
                                                    pack_element <= 4'd0;
                                                    state <= TILE_READ;
                                                end else begin
                                                    input_row <= input_row + 1'b1;
                                                end
                                            end else begin
                                                input_col <= input_col + 1'b1;
                                            end
                                        end
                                        default: begin end
                                    endcase
                                end
                            end
                        end else begin
                            state <= MESSAGE;
                            error_message <= 1'b1;
                            message_pos <= 4'd0;
                        end
                    end
                end
                TILE_READ: begin
                    state <= TILE_PACK;
                end
                TILE_PACK: begin
                    // Out-of-range cells are zero, never stale RAM from the previous request.
                    tile_data[pack_element*16 +: 16] <= !pack_in_range ? 16'd0 :
                                                       load_matrix ? b_pack_q : a_pack_q;
                    if (pack_element == 4'd15)
                        state <= TILE_LOAD;
                    else begin
                        pack_element <= pack_element + 1'b1;
                        state <= TILE_READ;
                    end
                end
                TILE_LOAD: begin
                    if (core_load_ready) begin
                        pack_element <= 4'd0;
                        if (load_tile != 2'd3) begin
                            load_tile <= load_tile + 1'b1;
                            state <= TILE_READ;
                        end else if (!load_matrix) begin
                            load_matrix <= 1'b1;
                            load_tile <= 2'd0;
                            state <= TILE_READ;
                        end else begin
                            state <= CORE_START;
                        end
                    end
                end
                CORE_START: begin
                    if (core_start_ready)
                        state <= CORE_WAIT;
                end
                CORE_WAIT: begin
                    if (core_done) begin
                        header_pos <= 3'd0;
                        state <= HEADER;
                    end
                end
                HEADER: begin
                    if (tx_ready) begin
                        if (header_pos == 3'd6) begin
                            result_row <= 3'd0;
                            result_col <= 3'd0;
                            state <= READ_RESULT;
                        end else begin
                            header_pos <= header_pos + 1'b1;
                        end
                    end
                end
                READ_RESULT: begin
                    state <= CONVERT_START;
                end
                CONVERT_START: begin
                    result_negative <= result_value[34];
                    binary_shift <= result_value[34] ? (~result_value + 35'd1) : result_value;
                    bcd <= 44'd0;
                    conversion_left <= 6'd35;
                    decimal_pos <= 4'd10;
                    leading_digit <= 1'b0;
                    state <= CONVERT;
                end
                CONVERT: begin
                    bcd <= {bcd_adjusted[42:0], binary_shift[34]};
                    binary_shift <= {binary_shift[33:0], 1'b0};
                    conversion_left <= conversion_left - 1'b1;
                    if (conversion_left == 6'd1)
                        state <= SIGN;
                end
                SIGN: begin
                    if (!result_negative || tx_ready)
                        state <= DIGITS;
                end
                DIGITS: begin
                    if (!leading_digit && bcd[43:40] == 4'd0 && decimal_pos != 4'd0) begin
                        bcd <= {bcd[39:0], 4'd0};
                        decimal_pos <= decimal_pos - 1'b1;
                    end else if (tx_ready) begin
                        leading_digit <= 1'b1;
                        if (decimal_pos == 4'd0) begin
                            state <= SEPARATOR;
                        end else begin
                            bcd <= {bcd[39:0], 4'd0};
                            decimal_pos <= decimal_pos - 1'b1;
                        end
                    end
                end
                SEPARATOR: begin
                    if (tx_ready) begin
                        if (result_col == cols_n - 1'b1) begin
                            state <= LINE_FEED;
                        end else begin
                            result_col <= result_col + 1'b1;
                            state <= READ_RESULT;
                        end
                    end
                end
                LINE_FEED: begin
                    if (tx_ready) begin
                        if (result_row == rows_m - 1'b1) begin
                            state <= MESSAGE;
                            error_message <= 1'b0;
                            message_pos <= 4'd0;
                        end else begin
                            result_row <= result_row + 1'b1;
                            result_col <= 3'd0;
                            state <= READ_RESULT;
                        end
                    end
                end
                default: begin
                    state <= MESSAGE;
                    error_message <= 1'b1;
                    message_pos <= 4'd0;
                end
            endcase
        end
    end

    // synthesis translate_off
    reg [6:0] checked_results;
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n)
            checked_results <= 7'd0;
        else if (core_reset || state == CORE_START)
            checked_results <= 7'd0;
        else if (state == CORE_WAIT) begin
            if (core_result_valid) begin
                if (checked_results >= 7'd64 || core_result_addr !== checked_results[5:0]) begin
                    $display("ERROR: accelerator result sequence is not 0..63");
                    $stop;
                end
                checked_results <= checked_results + 1'b1;
            end
            if (core_done && checked_results !== 7'd64) begin
                $display("ERROR: accelerator done before all 64 C values were stored");
                $stop;
            end
        end
    end
    // synthesis translate_on
endmodule
__MATMUL_FILE_013__
chmod 664 -- rtl/matrix_uart.sv

cat > rtl/sevenseg_scan.sv <<'__MATMUL_FILE_014__'
`timescale 1ns/1ps
module sevenseg_scan (
    input  wire       clk,
    input  wire       reset_n,
    input  wire       enable,
    input  wire [3:0] digit,
    output reg  [3:0] digit_n,
    output reg  [7:0] seg_n
);
    reg [7:0] segments;
    reg [8:0] blank_count;

    always @* begin
        // {dp,g,f,e,d,c,b,a}, common anode; decimal point stays off.
        case (digit)
            4'd0: segments = 8'hc0;
            4'd1: segments = 8'hf9;
            4'd2: segments = 8'ha4;
            4'd3: segments = 8'hb0;
            4'd4: segments = 8'h99;
            4'd5: segments = 8'h92;
            4'd6: segments = 8'h82;
            4'd7: segments = 8'hf8;
            4'd8: segments = 8'h80;
            4'd9: segments = 8'h90;
            default: segments = 8'hff;
        endcase
    end

    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            blank_count <= 9'd0;
            digit_n <= 4'b1111;
            seg_n <= 8'hff;
        end else if (!enable) begin
            blank_count <= 9'd0;
            digit_n <= 4'b1111;
            seg_n <= 8'hff;
        end else if (digit_n != 4'b1111 && seg_n != segments) begin
            digit_n <= 4'b1111;
            blank_count <= 9'd0;
        end else if (digit_n == 4'b1111) begin
            // Allow the PNP driver to turn off before changing shared segments.
            if (blank_count == 9'd249)
                seg_n <= segments;
            if (blank_count == 9'd499) begin
                // DIG1 / PIN_133 follows dig[0] in the vendor examples.
                digit_n <= 4'b1110;
                blank_count <= 9'd0;
            end else begin
                blank_count <= blank_count + 1'b1;
            end
        end
    end
endmodule
__MATMUL_FILE_014__
chmod 664 -- rtl/sevenseg_scan.sv

cat > rtl/uart_rx.sv <<'__MATMUL_FILE_015__'
`timescale 1ns / 1ps

module uart_rx (
    input  wire       clk,
    input  wire       reset_n,
    input  wire       rx_enable,
    input  wire       rx,
    output reg  [7:0] data,
    output reg        valid
);
    localparam [12:0] BIT_LAST = 13'd5207;
    localparam [12:0] HALF_LAST = 13'd2603;

    (* preserve *) reg rx_meta;
    (* preserve *) reg rx_sync;
    reg rx_previous;
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            rx_meta <= 1'b1;
            rx_sync <= 1'b1;
            rx_previous <= 1'b1;
        end else begin
            rx_meta <= rx;
            rx_sync <= rx_meta;
            rx_previous <= rx_sync;
        end
    end

    reg bps_start;
    reg [12:0] baud_count;
    reg [3:0] num;
    reg [7:0] shift_data;
    // Clock enable at each bit midpoint; never used as a separate clock.
    wire clk_bps = bps_start && (baud_count == HALF_LAST);
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n)
            baud_count <= 13'd0;
        else if (!rx_enable || !bps_start || baud_count == BIT_LAST)
            baud_count <= 13'd0;
        else
            baud_count <= baud_count + 1'b1;
    end

    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            bps_start <= 1'b0;
            data <= 8'd0;
            valid <= 1'b0;
            shift_data <= 8'd0;
            num <= 4'd0;
        end else begin
            valid <= 1'b0;
            if (!rx_enable) begin
                bps_start <= 1'b0;
                num <= 4'd0;
                shift_data <= 8'd0;
                data <= 8'd0;
            end else if (!bps_start) begin
                num <= 4'd0;
                if (rx_previous && !rx_sync)
                    bps_start <= 1'b1;
            end else if (clk_bps) begin
                if (num == 4'd0) begin
                    if (rx_sync)
                        bps_start <= 1'b0;
                    else
                        num <= 4'd1;
                end else if (num <= 4'd8) begin
                    shift_data[num - 1'b1] <= rx_sync;
                    num <= num + 1'b1;
                end else begin
                    bps_start <= 1'b0;
                    if (rx_sync) begin
                        data <= shift_data;
                        valid <= 1'b1;
                    end
                end
            end
        end
    end
endmodule
__MATMUL_FILE_015__
chmod 664 -- rtl/uart_rx.sv

cat > rtl/uart_tx.sv <<'__MATMUL_FILE_016__'
`timescale 1ns/1ps
module uart_tx (
    input  wire       clk,
    input  wire       reset_n,
    input  wire       enable,
    input  wire [7:0] data,
    output reg        tx,
    output reg        busy
);
    // 50 MHz / 5208 = 9600.614 baud; all timing stays on clk.
    localparam [12:0] BIT_LAST = 13'd5207;
    reg [12:0] bit_count;
    reg [3:0] bit_index;
    reg [9:0] frame;

    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            tx <= 1'b1;
            busy <= 1'b0;
            bit_count <= 13'd0;
            bit_index <= 4'd0;
            frame <= 10'h3ff;
        end else if (!busy) begin
            tx <= 1'b1;
            bit_count <= 13'd0;
            bit_index <= 4'd0;
            if (enable) begin
                frame <= {1'b1, data, 1'b0};
                tx <= 1'b0;
                busy <= 1'b1;
            end
        end else if (bit_count == BIT_LAST) begin
            bit_count <= 13'd0;
            if (bit_index == 4'd9) begin
                tx <= 1'b1;
                busy <= 1'b0;
            end else begin
                frame <= {1'b1, frame[9:1]};
                tx <= frame[1];
                bit_index <= bit_index + 1'b1;
            end
        end else begin
            bit_count <= bit_count + 1'b1;
        end
    end
endmodule
__MATMUL_FILE_016__
chmod 664 -- rtl/uart_tx.sv

cat > tb/reference/tb_matmul8x8_15dsp_1logic.sv <<'__MATMUL_FILE_017__'
`timescale 1ns/1ps
`default_nettype none

module tb_matmul8x8_15dsp_1logic;
    parameter integer DATA_W = 16;
    localparam integer ACC_W = 2*DATA_W + 3;
    localparam integer STEPS_PER_K = 4;
    localparam integer EXPECTED_ISSUES = 8*STEPS_PER_K;
    localparam integer EXPECTED_CYCLES = 4*(3 + 2*STEPS_PER_K + 2) + 64;
    localparam integer VMIN = -(1 << (DATA_W-1));
    localparam integer VMAX =  (1 << (DATA_W-1)) - 1;

    logic clk = 1'b0;
    always #5 clk = ~clk;
    logic rst = 1'b1;
    logic load_valid = 0, load_matrix = 0;
    wire load_ready;
    logic [5:0] load_addr = 0;
    logic signed [DATA_W-1:0] load_data = 0;
    logic start = 0;
    wire start_ready, busy, done;
    wire result_valid;
    logic result_ready = 1;
    wire [5:0] result_addr;
    wire signed [ACC_W-1:0] result_data;

    matmul8x8_15dsp_1logic #(.DATA_W(DATA_W), .ACC_W(ACC_W)) dut (.*);

    // Check elaborated branch selection. RTL simulation cannot prove which
    // physical resources Quartus will use; that needs a synthesis report.
    wire [15:0] logic_selection;
    // Simulation-only RAM visibility; these are NOT asynchronous RTL ports.
    wire signed [ACC_W-1:0] accum_view [0:63];
    genvar grid_r, grid_c, local_slot;
    generate
        for (grid_r = 0; grid_r < 4; grid_r = grid_r + 1) begin : g_style_row
            for (grid_c = 0; grid_c < 4; grid_c = grid_c + 1) begin : g_style_col
                assign logic_selection[4*grid_r+grid_c] =
                    dut.g_grid_row[grid_r].g_grid_col[grid_c].u_grid.USE_LOGIC_MULT;
                for (local_slot = 0; local_slot < 4; local_slot = local_slot + 1) begin : g_acc_view
                    assign accum_view[(2*grid_r+local_slot/2)*8+2*grid_c+local_slot%2] =
                        dut.g_grid_row[grid_r].g_grid_col[grid_c].u_grid.u_accum.mem[local_slot];
                end

                wire compute_read = dut.g_grid_row[grid_r].g_grid_col[grid_c].u_grid.step_valid;
                wire output_read = dut.g_grid_row[grid_r].g_grid_col[grid_c].u_grid.readout_valid;
                wire ram_read = dut.g_grid_row[grid_r].g_grid_col[grid_c].u_grid.u_accum.rd_en;
                wire ram_write = dut.g_grid_row[grid_r].g_grid_col[grid_c].u_grid.u_accum.wr_en;
                wire [1:0] read_addr = dut.g_grid_row[grid_r].g_grid_col[grid_c].u_grid.u_accum.rd_addr;
                wire [1:0] write_addr = dut.g_grid_row[grid_r].g_grid_col[grid_c].u_grid.u_accum.wr_addr;
                integer compute_reads = 0, result_reads = 0, acc_writes = 0;
                logic [3:0] initialized = 0;
                always @(posedge clk) begin
                    if (rst || (start && start_ready)) begin
                        compute_reads = 0;
                        result_reads = 0;
                        acc_writes = 0;
                        initialized = 0;
                    end else begin
                        if (ram_read && ram_write && read_addr == write_addr)
                            $fatal(1, "Accumulator read/write collision at G%0d%0d", grid_r, grid_c);
                        if (compute_read && output_read)
                            $fatal(1, "Compute/output shared a RAM read port");
                        if (compute_read) begin
                            if (!dut.first_step && !initialized[read_addr])
                                $fatal(1, "Accumulation used a stale/uninitialized sum");
                            compute_reads = compute_reads + 1;
                        end
                        if (output_read) begin
                            if (initialized !== 4'hf || ram_write)
                                $fatal(1, "Result read before all sums were ready");
                            result_reads = result_reads + 1;
                        end
                        if (ram_write) begin
                            initialized[write_addr] = 1'b1;
                            acc_writes = acc_writes + 1;
                        end
                    end
                end
                always @(negedge clk) begin
                    if (!rst && done) begin
                        if (compute_reads != 32 || acc_writes != 32 || result_reads != 4)
                            $fatal(1, "G%0d%0d unexpected RAM counts %0d/%0d/%0d",
                                   grid_r, grid_c, compute_reads, acc_writes, result_reads);
                    end
                end
            end
        end
    endgenerate

    logic signed [DATA_W-1:0] a [0:63];
    logic signed [DATA_W-1:0] b [0:63];
    longint signed golden [0:63];
    logic [31:0] rng = 32'h4c2a917d;
    integer pass_count = 0;
    integer issue_count = 0, read_count = 0, active_cycles = 0;

    // Independent reference for EVERY output after each scalar K step.
    integer issued_steps = 0;
    integer pending_k, pending_dest, pending_step, mon_k, mon_n, mon_dest;
    bit pending_valid = 0, accepted_step;
    logic signed [ACC_W-1:0] old_accum [0:63];
    logic [7:0] seen_a [0:3];
    logic [7:0] seen_b [0:3];
    integer reads_a [0:3];
    integer reads_b [0:3];
    // Simulation-only visibility for independently checking the tile layout.
    wire [2*DATA_W-1:0] stored_a [0:3][0:7];
    wire [2*DATA_W-1:0] stored_b [0:3][0:7];

    function automatic longint signed partial_sum(input integer row,
                                                  input integer col,
                                                  input integer last_k);
        integer k;
        begin
            partial_sum = 0;
            for (k = 0; k <= last_k; k = k + 1)
                partial_sum = partial_sum + longint'(a[8*row+k]) * longint'(b[8*k+col]);
        end
    endfunction

    // Observe the actual read port of each physical bank instance. Require
    // every input address to be read once, in order, per matrix product.
    genvar bank, word_index;
    generate
        for (bank = 0; bank < 4; bank = bank + 1) begin : g_read_monitor
            for (word_index = 0; word_index < 8; word_index = word_index + 1) begin : g_storage_view
                assign stored_a[bank][word_index] = dut.g_banks[bank].u_a.mem[word_index];
                assign stored_b[bank][word_index] = dut.g_banks[bank].u_b.mem[word_index];
            end

            // Check EVERY scalar write: the other half-word must retain
            // its exact previous bits, including X before initialization.
            integer written_addr_a, written_addr_b;
            logic [2*DATA_W-1:0] expected_word_a, expected_word_b;
            always @(posedge clk) begin
                if (dut.g_banks[bank].u_a.wr_en) begin
                    if (dut.g_banks[bank].u_a.rd_en)
                        $fatal(1, "Unexpected concurrent A load/read");
                    written_addr_a = dut.g_banks[bank].u_a.wr_addr;
                    expected_word_a = stored_a[bank][written_addr_a];
                    expected_word_a[dut.g_banks[bank].u_a.wr_lane*DATA_W +: DATA_W] = load_data;
                    #1;
                    if (stored_a[bank][written_addr_a] !== expected_word_a)
                        $fatal(1, "A bank %0d write corrupted a packed word", bank);
                end
            end
            always @(posedge clk) begin
                if (dut.g_banks[bank].u_b.wr_en) begin
                    if (dut.g_banks[bank].u_b.rd_en)
                        $fatal(1, "Unexpected concurrent B load/read");
                    written_addr_b = dut.g_banks[bank].u_b.wr_addr;
                    expected_word_b = stored_b[bank][written_addr_b];
                    expected_word_b[dut.g_banks[bank].u_b.wr_lane*DATA_W +: DATA_W] = load_data;
                    #1;
                    if (stored_b[bank][written_addr_b] !== expected_word_b)
                        $fatal(1, "B bank %0d write corrupted a packed word", bank);
                end
            end

            always @(posedge clk) begin
                if (rst || (start && start_ready)) begin
                    seen_a[bank] <= '0;
                    seen_b[bank] <= '0;
                    reads_a[bank] <= 0;
                    reads_b[bank] <= 0;
                end else begin
                    if (dut.g_banks[bank].u_a.rd_en) begin
                        if (!busy || seen_a[bank][dut.g_banks[bank].u_a.rd_addr] ||
                            dut.g_banks[bank].u_a.rd_addr !== reads_a[bank])
                            $fatal(1, "Duplicate/unexpected A bank %0d read", bank);
                        seen_a[bank][dut.g_banks[bank].u_a.rd_addr] <= 1'b1;
                        reads_a[bank] <= reads_a[bank] + 1;
                    end
                    if (dut.g_banks[bank].u_b.rd_en) begin
                        if (!busy || seen_b[bank][dut.g_banks[bank].u_b.rd_addr] ||
                            dut.g_banks[bank].u_b.rd_addr !== reads_b[bank])
                            $fatal(1, "Duplicate/unexpected B bank %0d read", bank);
                        seen_b[bank][dut.g_banks[bank].u_b.rd_addr] <= 1'b1;
                        reads_b[bank] <= reads_b[bank] + 1;
                    end
                end
            end
        end
    endgenerate

    always @(posedge clk) begin
        if (rst || (start && start_ready)) begin
            pending_valid = 0;
            issued_steps = 0;
        end else begin
            accepted_step = dut.issue;
            if (accepted_step) begin
                mon_k = issued_steps/STEPS_PER_K;
                mon_dest = issued_steps%STEPS_PER_K;
                if (mon_k >= 8 || dut.k_tile !== mon_k/2 ||
                    dut.first_step !== (mon_k == 0) || dut.phase !== (mon_k%2 == 1))
                    $fatal(1, "Incorrect first_step/phase/K at issue %0d", mon_k);
                if (dut.last_step !== (issued_steps%(2*STEPS_PER_K) == 2*STEPS_PER_K-1))
                    $fatal(1, "Incorrect last_step at issue %0d", issued_steps);
                if (dut.issue_index[1:0] !== mon_dest)
                    $fatal(1, "Incorrect shared-MAC destination at issue %0d", issued_steps);
                for (mon_n = 0; mon_n < 8; mon_n = mon_n + 1) begin
                    if (dut.a_bus[mon_n] !== a[8*mon_n+mon_k] ||
                        dut.b_bus[mon_n] !== b[8*mon_k+mon_n])
                        $fatal(1, "Wrong shared A/B data at index=%0d k=%0d", mon_n, mon_k);
                end
            end
            for (mon_n = 0; mon_n < 64; mon_n = mon_n + 1)
                old_accum[mon_n] = accum_view[mon_n];
            #1;
            // The same ONE local destination updates in each of the 16
            // grids, including G33, which selects the logic multiplier.
            for (mon_n = 0; mon_n < 64; mon_n = mon_n + 1) begin
                if (pending_valid &&
                    2*((mon_n/8)%2) + mon_n%2 == pending_dest) begin
                    if (longint'(accum_view[mon_n]) !== partial_sum(mon_n/8, mon_n%8, pending_k))
                        $fatal(1, "Partial C[%0d,%0d] wrong after k=%0d", mon_n/8, mon_n%8, pending_k);
                end else if (accum_view[mon_n] !== old_accum[mon_n])
                    $fatal(1, "Inactive accumulator changed at C[%0d]", mon_n);
            end
            if (dut.grid_done !== {16{pending_valid &&
                (pending_step%(2*STEPS_PER_K) == 2*STEPS_PER_K-1)}})
                $fatal(1, "All 16 chunk_done flags must track the same last step");
            pending_valid = accepted_step;
            if (accepted_step) begin
                pending_k = mon_k;
                pending_dest = mon_dest;
                pending_step = issued_steps;
                issued_steps = issued_steps + 1;
            end
        end
    end

    function automatic [31:0] next_random;
        begin
            rng = rng ^ (rng << 13);
            rng = rng ^ (rng >> 17);
            rng = rng ^ (rng << 5);
            next_random = rng;
        end
    endfunction

    // Count actual parallel work and source reads, independently of FSM timing.
    always @(posedge clk) begin
        if (rst || (start && start_ready)) begin
            issue_count = 0;
            read_count = 0;
            active_cycles = 0;
        end else if (busy) begin
            active_cycles = active_cycles + 1;
            if (dut.issue) issue_count = issue_count + 1;
            if (dut.ram_rd_en) read_count = read_count + 1;
        end
    end

    task automatic reset_core;
        begin
            @(negedge clk);
            rst = 1;
            start = 0;
            load_valid = 0;
            result_ready = 1;
            repeat (3) @(negedge clk);
            rst = 0;
            @(negedge clk);
            if (busy || result_valid || done || start_ready)
                $fatal(1, "Reset did not clear controller/input-valid masks");
        end
    endtask

    task automatic write_element(input bit matrix_sel, input integer addr,
                                 input logic signed [DATA_W-1:0] data);
        begin
            @(negedge clk);
            load_valid = 1;
            load_matrix = matrix_sel;
            load_addr = addr[5:0];
            load_data = data;
            @(posedge clk);
            if (!load_ready) $fatal(1, "Input write was not accepted");
        end
    endtask

    task automatic load_matrices;
        integer n, addr;
        begin
            // A permutation of all addresses catches assumptions about
            // strictly ordered loading. Interleave A and B writes.
            for (n = 0; n < 64; n = n + 1) begin
                addr = (5*n + 3) % 64;
                write_element(0, addr, a[addr]);
                write_element(1, addr, b[addr]);
            end
            @(negedge clk);
            load_valid = 0;
        end
    endtask

    task automatic check_storage;
        integer bank_id, k;
        logic [2*DATA_W-1:0] expected_a, expected_b;
        begin
            for (bank_id = 0; bank_id < 4; bank_id = bank_id + 1)
                for (k = 0; k < 8; k = k + 1) begin
                    expected_a = {a[8*(2*bank_id+1)+k], a[8*(2*bank_id)+k]};
                    expected_b = {b[8*k+2*bank_id+1], b[8*k+2*bank_id]};
                    if (stored_a[bank_id][k] !== expected_a || stored_b[bank_id][k] !== expected_b)
                        $fatal(1, "Tile packing wrong: bank=%0d word=%0d", bank_id, k);
                end
        end
    endtask

    // Example host-side tile loader using the unchanged scalar interface.
    task automatic load_tile(input bit matrix_sel, input integer tile_row,
                              input integer tile_col);
        integer r, c, addr;
        begin
            for (r = 0; r < 2; r = r + 1)
                for (c = 0; c < 2; c = c + 1) begin
                    addr = 8*(2*tile_row+r) + 2*tile_col+c;
                    write_element(matrix_sel, addr, matrix_sel ? b[addr] : a[addr]);
                end
        end
    endtask

    task automatic load_matrices_tiled;
        integer tile_row, tile_col;
        begin
            for (tile_row = 0; tile_row < 4; tile_row = tile_row + 1)
                for (tile_col = 0; tile_col < 4; tile_col = tile_col + 1) begin
                    load_tile(0, tile_row, tile_col);
                    load_tile(1, tile_row, tile_col);
                end
            @(negedge clk);
            load_valid = 0;
        end
    endtask

    task automatic patch_element(input bit matrix_sel, input integer addr,
                                  input logic signed [DATA_W-1:0] value);
        begin
            if (matrix_sel) b[addr] = value;
            else            a[addr] = value;
            write_element(matrix_sel, addr, value);
            @(negedge clk);
            load_valid = 0;
        end
    endtask

    task automatic compute_golden;
        integer i, j, k;
        longint signed sum;
        begin
            for (i = 0; i < 8; i = i + 1)
                for (j = 0; j < 8; j = j + 1) begin
                    sum = 0;
                    for (k = 0; k < 8; k = k + 1)
                        sum = sum + longint'(a[8*i+k]) * longint'(b[8*k+j]);
                    golden[8*i+j] = sum;
                end
        end
    endtask

    task automatic run_case(input string label_text, input bit reload,
                            input bit stalls, input bit inject_busy_requests);
        integer count, cycles, forced_stall, final_stall, expected_addr, bank_index;
        logic [63:0] seen;
        bit previous_stall, finished;
        logic [5:0] held_addr;
        logic signed [ACC_W-1:0] held_data;
        logic [31:0] rv;
        begin
            compute_golden();
            if (reload) load_matrices();
            check_storage();
            @(negedge clk);
            start = 1;
            @(posedge clk);
            if (!start_ready) $fatal(1, "start_ready low for %s", label_text);
            @(negedge clk);
            start = 0;
            count = 0;
            cycles = 0;
            forced_stall = 0;
            final_stall = 0;
            seen = '0;
            previous_stall = 0;
            finished = 0;
            while (!finished) begin
                // Drive at falling edges; check the handshake at rising edges.
                rv = next_random();
                result_ready = !stalls || (rv[1:0] != 0);
                if (stalls && result_valid && count == 0 && forced_stall < 8) begin
                    result_ready = 0;
                    forced_stall = forced_stall + 1;
                end
                if (stalls && result_valid && count == 63 && final_stall < 8) begin
                    result_ready = 0;
                    final_stall = final_stall + 1;
                end
                // Pulses while busy must neither overwrite RAM nor restart C.
                load_valid = inject_busy_requests && cycles >= 5 && cycles <= 7;
                start = load_valid;
                load_matrix = 0;
                load_addr = 0;
                load_data = VMAX;

                @(posedge clk);
                if (load_ready || start_ready)
                    $fatal(1, "Ready asserted while processing %s", label_text);
                if (previous_stall &&
                    (!result_valid || result_addr !== held_addr || result_data !== held_data))
                    $fatal(1, "Output changed during backpressure: %s", label_text);
                if (result_valid && result_ready) begin
                    // Every tile finishes together; serialize C row-major.
                    expected_addr = count;
                    if (count >= 64 || result_addr !== expected_addr || seen[result_addr])
                        $fatal(1, "Output address/order mismatch: got %0d expected %0d", result_addr, expected_addr);
                    if (result_data !== golden[result_addr][ACC_W-1:0])
                        $fatal(1, "%s C[%0d]: got %0d expected %0d", label_text,
                               result_addr, $signed(result_data), golden[result_addr]);
                    seen[result_addr] = 1'b1;
                    count = count + 1;
                end
                previous_stall = result_valid && !result_ready;
                held_addr = result_addr;
                held_data = result_data;
                #1;
                if (done) begin
                    if (count != 64 || !(&seen) || busy || result_valid)
                        $fatal(1, "Incorrect completion handshake: %s", label_text);
                    if (issue_count != EXPECTED_ISSUES || read_count != 8)
                        $fatal(1, "Expected %0d issue and 8 RAM-read cycles, got %0d/%0d", EXPECTED_ISSUES, issue_count, read_count);
                    if (!stalls && active_cycles != EXPECTED_CYCLES)
                        $fatal(1, "Expected %0d no-stall cycles, got %0d", EXPECTED_CYCLES, active_cycles);
                    for (bank_index = 0; bank_index < 4; bank_index = bank_index + 1) begin
                        if (reads_a[bank_index] != 8 || reads_b[bank_index] != 8 ||
                            seen_a[bank_index] !== 8'hff || seen_b[bank_index] !== 8'hff)
                            $fatal(1, "Inputs were not read exactly once in bank %0d", bank_index);
                    end
                    finished = 1;
                end
                cycles = cycles + 1;
                if (cycles > 1000) $fatal(1, "Timeout: %s", label_text);
                @(negedge clk);
            end
            start = 0;
            load_valid = 0;
            result_ready = 1;
            pass_count = pass_count + 1;
            if (pass_count <= 8)
                $display("PASS %-24s cycles=%0d issue=%0d word_reads=%0d scalar_reads=%0d", label_text,
                         active_cycles, issue_count, read_count*8, read_count*16);
            @(posedge clk);
            #1;
            if (done) $fatal(1, "done must be a one-cycle pulse");
        end
    endtask

    integer n, trial, lane;
    logic [31:0] random_word;
    initial begin
        if ($test$plusargs("vcd")) begin
            $dumpfile($sformatf("build/matmul8x8_15dsp_1logic_dw%0d.vcd", DATA_W));
            $dumpvars(0, tb_matmul8x8_15dsp_1logic);
        end
        #1;
        if (logic_selection !== 16'h8000)
            $fatal(1, "Only G33 must select the logic multiplier branch");
        $display("RTL STYLE PASS: 15 dsp-preferred branches + G33 logic branch (not a physical mapping report)");
        reset_core();

        // Starting with missing input elements must have no effect.
        @(negedge clk); start = 1;
        repeat (3) begin
            @(posedge clk); #1;
            if (busy || start_ready) $fatal(1, "Started before full A/B load");
            @(negedge clk);
        end
        start = 0;

        // A single missing element must block start, including the final
        // cycle that writes it. Simultaneous load/start gives load priority.
        for (n = 0; n < 64; n = n + 1) begin a[n] = 0; b[n] = 0; end
        for (n = 0; n < 64; n = n + 1) write_element(0, n, a[n]);
        for (n = 0; n < 63; n = n + 1) write_element(1, n, b[n]);
        @(negedge clk); load_valid = 0; start = 1;
        @(posedge clk); #1;
        if (busy || start_ready) $fatal(1, "Started with B[63] missing");
        write_element(1, 63, b[63]);
        #1;
        if (busy || start_ready) $fatal(1, "Start overrode the final input load");
        @(negedge clk); load_valid = 0; start = 0;

        for (n = 0; n < 64; n = n + 1) begin a[n] = 0; b[n] = n-8; end
        run_case("zero", 1, 0, 0);
        for (n = 0; n < 64; n = n + 1) begin
            a[n] = (n/8 == n%8) ? 1 : 0;
            b[n] = 3*n - 20;
        end
        run_case("identity_signed", 1, 0, 1);
        run_case("reuse_without_reload", 0, 1, 1);
        for (n = 0; n < 64; n = n + 1) begin a[n] = VMIN; b[n] = VMIN; end
        run_case("minimum_times_minimum", 1, 1, 0);
        for (n = 0; n < 64; n = n + 1) begin a[n] = VMAX; b[n] = VMAX; end
        run_case("maximum_times_maximum", 1, 0, 0);
        for (n = 0; n < 64; n = n + 1) begin a[n] = VMIN; b[n] = VMAX; end
        run_case("minimum_times_maximum", 1, 1, 0);
        for (n = 0; n < 64; n = n + 1) begin
            a[n] = n%2 ? VMIN : VMAX;
            b[n] = (n/8)%2 ? VMAX : VMIN;
        end
        run_case("mixed_extremes", 1, 1, 1);

        // Only G33 can have nonzero outputs. Exercise all four of its
        // destinations with mixed signs and full-width operands.
        for (n = 0; n < 64; n = n + 1) begin
            a[n] = (n/8 >= 6) ? ((n%3 == 0) ? VMIN : VMAX) : 0;
            b[n] = (n%8 >= 6) ? ((n%5 == 0) ? VMIN : VMAX) : 0;
        end
        run_case("logic_grid_only", 1, 0, 0);

        // Isolate every K lane, especially the new k=4..7. Nonzero data
        // in every row/column also exercises all 16 grids/all banks.
        for (lane = 0; lane < 8; lane = lane + 1) begin
            for (n = 0; n < 64; n = n + 1) begin
                a[n] = (n%8 == lane) ? n/8-3 : 0;
                b[n] = (n/8 == lane) ? 2*(n%8)-7 : 0;
            end
            run_case($sformatf("isolated_k_%0d", lane), 1, lane%2, 0);
        end
        for (n = 0; n < 64; n = n + 1) begin
            a[n] = 2*n-63;
            b[n] = (n/8 == n%8) ? 1 : 0;
        end
        run_case("right_identity", 1, 0, 0);

        // Explicitly load each 2x2 tile instead of permuted scalar addresses.
        for (n = 0; n < 64; n = n + 1) begin
            a[n] = 7*n-101;
            b[n] = 3*n-87;
        end
        load_matrices_tiled();
        run_case("tile_ordered_load", 0, 0, 0);

        // Change only one half-word, rerun without reloading other values.
        patch_element(0, 8*2+5, VMIN);
        run_case("patch_A_low_lane", 0, 0, 0);
        patch_element(0, 8*3+5, VMAX);
        run_case("patch_A_high_lane", 0, 1, 0);
        patch_element(1, 8*6+4, VMIN);
        run_case("patch_B_low_lane", 0, 0, 0);
        patch_element(1, 8*6+5, VMAX);
        run_case("patch_B_high_lane", 0, 1, 0);

        for (trial = 0; trial < 100; trial = trial + 1) begin
            for (n = 0; n < 64; n = n + 1) begin
                random_word = next_random(); a[n] = random_word[DATA_W-1:0];
                random_word = next_random(); b[n] = random_word[DATA_W-1:0];
            end
            run_case($sformatf("random_%0d", trial), 1, trial%2, trial%3 == 0);
        end

        // Abort in-flight work, reset the load masks, then recover normally.
        @(negedge clk); start = 1;
        @(posedge clk);
        if (!start_ready) $fatal(1, "Cannot start reset-abort test");
        @(negedge clk); start = 0;
        repeat (10) @(negedge clk);
        reset_core();
        run_case("recovery_after_reset", 1, 1, 1);

        // Reset while a valid output is stalled, then fully reload/restart.
        @(negedge clk); start = 1; result_ready = 0;
        @(posedge clk);
        if (!start_ready) $fatal(1, "Cannot start output-reset test");
        @(negedge clk); start = 0;
        while (!result_valid) @(negedge clk);
        repeat (3) @(negedge clk);
        reset_core();
        run_case("recovery_output_reset", 1, 0, 0);

        if (pass_count != 124) $fatal(1, "Unexpected number of completed cases");
        $display("ACCUM RAM PASS: per grid/run 32 compute reads, 32 writes, 4 result reads; zero read/write collisions");
        $display("ALL PASS: %0d matrix products, DATA_W=%0d ACC_W=%0d, 16 concurrent 1-MAC grids (15 dsp-preferred + 1 logic)", pass_count, DATA_W, ACC_W);
        $finish;
    end

    initial begin
        #2000000;
        $fatal(1, "Global simulation timeout");
    end
endmodule

`default_nettype wire
__MATMUL_FILE_017__
chmod 664 -- tb/reference/tb_matmul8x8_15dsp_1logic.sv

cat > tb/run.sh <<'__MATMUL_FILE_018__'
#!/usr/bin/env bash
set -euo pipefail
project_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd -- "$project_root"
mkdir -p build/timing
command -v iverilog >/dev/null || { echo 'ERROR: install Icarus Verilog (iverilog and vvp).' >&2; exit 127; }
command -v vvp >/dev/null || { echo 'ERROR: vvp is missing.' >&2; exit 127; }
mode="${1:-full}"
case "$mode" in full|quick|native|waves) ;; *) echo 'Usage: bash tb/run.sh [full|quick|native|waves]' >&2; exit 2;; esac
native_sources=(rtl/accelerator/tiled_bram_bank.sv rtl/accelerator/grid_accum_bram.sv
 rtl/accelerator/pe_grid2x2_1mac_mixed.sv rtl/accelerator/matmul8x8_15dsp_1logic.sv)
if [[ "$mode" == native ]]; then
 top=tb_matmul8x8_15dsp_1logic
 tb_source=tb/reference/tb_matmul8x8_15dsp_1logic.sv
 sources=("${native_sources[@]}")
 log=build/timing/native.log
else
 top=tb_matmul_full
 tb_source=tb/tb_matmul_full.sv
 sources=("${native_sources[@]}" rtl/accelerator/matmul8x8_top.sv
 rtl/matrix_uart.sv rtl/uart_rx.sv rtl/uart_tx.sv)
 log=build/timing/matmul_full.log
fi
iverilog -g2012 -Wall -s "$top" -o "build/timing/$top.vvp" \
 "${sources[@]}" "$tb_source" 2>&1 | tee build/timing/compile.log
args=()
[[ "$mode" != quick ]] || args+=(+quick)
[[ "$mode" != waves ]] || args+=(+waves)
vvp -N "build/timing/$top.vvp" "${args[@]}" 2>&1 | tee "$log"
printf '\nLog: %s/%s\n' "$project_root" "$log"
__MATMUL_FILE_018__
chmod 775 -- tb/run.sh

cat > tb/tb_matmul_full.sv <<'__MATMUL_FILE_019__'
`timescale 1ns/1ps
`default_nettype none

// Profile the actual native 4x4 grid array (not the tile-loading adapter).
// All cycle numbers derive from the timestamp: no shared-counter races.
module native_profile(
 input wire clk,en,start_accept,done,
 input wire [2:0] state,
 input wire issue,
 input wire [2:0] issue_index,
 input wire [1:0] chunk,
 input wire [15:0] grid_done
);
 longint signed start_tick=-1,done_tick=-1;
 longint signed begin_tick[0:3][0:15],end_tick[0:3][0:15];
 integer occupancy[0:6];
 integer i,w;
 bit running=0;
 function automatic longint edge_number;
   edge_number=($time+10)/20;
 endfunction
 task automatic clear;
   integer c,g;
   begin
     start_tick=-1; done_tick=-1; running=0;
     for(c=0;c<7;c=c+1) occupancy[c]=0;
     for(c=0;c<4;c=c+1) for(g=0;g<16;g=g+1) begin
       begin_tick[c][g]=-1; end_tick[c][g]=-1;
     end
   end
 endtask
 initial clear();
 always @(posedge clk) begin
   if(en) begin
     if(start_accept) begin
       if(start_tick>=0) $fatal(1,"Duplicate native start");
       start_tick=edge_number(); running=1;
     end
     if(running) begin
       if(state<7) occupancy[state]=occupancy[state]+1;
       if(issue && issue_index==0)
         for(i=0;i<16;i=i+1) begin_tick[chunk][i]=edge_number();
     end
   end
   #1ps;
   if(en && running) begin
     for(i=0;i<16;i=i+1) if(grid_done[i]) begin
       if(begin_tick[chunk][i]<0 || end_tick[chunk][i]>=0)
         $fatal(1,"Unexpected grid done");
       end_tick[chunk][i]=edge_number();
     end
     if(done) begin done_tick=edge_number(); running=0; end
   end
 end
 task automatic cycles(input string label,input longint signed n);
   begin
     if(n<0) $fatal(1,"Missing timing: %s",label);
     $display("  %-34s %0d cycles | %0d ns | %0.3f us",label,n,n*20,n/50.0);
   end
 endtask
 task automatic report(input string label);
   integer c,g;
   begin
     if(start_tick<0 || done_tick<start_tick) $fatal(1,"Incomplete profile");
     $display("  COMPONENT PROFILE: %s",label);
     cycles("ACCEL_START_TO_DONE",done_tick-start_tick);
     cycles("STATE_FETCH0",occupancy[1]);
     cycles("STATE_FETCH1",occupancy[2]);
     cycles("STATE_CAPTURE1",occupancy[3]);
     cycles("STATE_ISSUE",occupancy[4]);
     cycles("STATE_DRAIN",occupancy[5]);
     cycles("STATE_WRITE_C",occupancy[6]);
     for(c=0;c<4;c=c+1) for(g=0;g<16;g=g+1) begin
       if(begin_tick[c][g]<0 || end_tick[c][g]<0) $fatal(1,"Missing chunk/grid");
       cycles($sformatf("GRID[%0d,%0d] CHUNK_%0d",g/4,g%4,c),end_tick[c][g]-begin_tick[c][g]);
     end
     $display("  Note: grid intervals overlap; do not sum them.");
   end
 endtask
endmodule

module tb_matmul_full;
 localparam integer CLK_NS=20,CPB=5208,BIT_NS=CPB*CLK_NS;
 localparam integer P_ZERO=0,P_IDENTITY=1,P_ONES=2,P_SINGLE=3,
                    P_SIGNED=4,P_MIN=5,P_MAX=6,P_BOUNDARY=7,P_RANDOM=8;
 reg clk=0;
 always #(CLK_NS/2) clk=~clk;
 function automatic longint edge_number;
   edge_number=($time+10)/20;
 endfunction
 string current_case="startup";
 integer passed_cases=0;
 reg signed [15:0] a[0:7][0:7],b[0:7][0:7];
 longint signed golden[0:7][0:7];
 integer rows_m,inner_k,cols_n;
 reg [31:0] rng;
 reg rst=1,load_valid=0,load_matrix=0,start=0,result_ready=1;
 reg [1:0] load_tile_id=0;
 reg [255:0] load_tile_data=0;
 wire load_ready,start_ready,busy,done,result_valid;
 wire [5:0] result_addr;
 wire signed [34:0] result_data;
 reg check_accel=0,stall_output=0;
 integer received,stalled_cycles;
 longint signed first_valid_cycle,first_accept_cycle,last_accept_cycle;
 bit was_stalled=0;
 reg [5:0] held_addr;
 reg signed [34:0] held_data;
 matmul8x8_top dut(.*);
 native_profile acc_profile(
   .clk(clk),.en(check_accel),.start_accept(start && start_ready),.done(done),
   .state(dut.native.state),.issue(dut.native.issue),
   .issue_index(dut.native.issue_index),.chunk(dut.native.k_tile),
   .grid_done(dut.native.grid_done)
 );
 always @(negedge clk) begin
   if(rst || !stall_output) result_ready=1;
   else result_ready=((edge_number()%7)>=3);
 end
 always @(posedge clk) begin
   if(rst || !check_accel) was_stalled=0;
   else begin
     if(was_stalled && (result_valid!==1'b1 || result_addr!==held_addr || result_data!==held_data))
       $fatal(1,"%s: output changed during stall",current_case);
     if(result_valid && !result_ready) stalled_cycles=stalled_cycles+1;
     if(result_valid && result_ready) begin
       if(received>=64 || result_addr!==received[5:0]) $fatal(1,"%s: output order",current_case);
       if($signed(result_data)!==golden[received/8][received%8])
         $fatal(1,"%s C[%0d,%0d]: expected=%0d actual=%0d",current_case,received/8,received%8,golden[received/8][received%8],$signed(result_data));
       if(received==0) first_accept_cycle=edge_number();
       last_accept_cycle=edge_number(); received=received+1;
     end
     was_stalled=result_valid && !result_ready;
     held_addr=result_addr; held_data=result_data;
   end
   #1ps;
   if(check_accel && !rst) begin
     if(result_valid && first_valid_cycle<0) first_valid_cycle=edge_number();
     if(done && (received!=64 || busy)) $fatal(1,"Done before all results");
   end
 end

 // System byte RX for parser tests, physical UART RX for the final two cases.
 reg sys_reset_n=0,serial_mode=0,host_rx=1;
 reg [7:0] byte_rx_data=0;
 reg byte_rx_valid=0;
 wire [7:0] physical_rx_data,sys_tx_data;
 wire physical_rx_valid,sys_tx_valid,tx_busy,fpga_tx;
 reg permit_tx=1;
 wire sys_tx_ready=permit_tx && !tx_busy;
 uart_rx physical_rx(.clk(clk),.reset_n(sys_reset_n),.rx_enable(1'b1),
   .rx(host_rx),.data(physical_rx_data),.valid(physical_rx_valid));
 matrix_uart system_dut(.clk(clk),.reset_n(sys_reset_n),.enable(1'b1),
   .rx_data(serial_mode ? physical_rx_data : byte_rx_data),
   .rx_valid(serial_mode ? physical_rx_valid : byte_rx_valid),
   .tx_data(sys_tx_data),.tx_valid(sys_tx_valid),.tx_ready(sys_tx_ready));
 uart_tx physical_tx(.clk(clk),.reset_n(sys_reset_n),
   .enable(sys_tx_valid && sys_tx_ready),.data(sys_tx_data),.tx(fpga_tx),.busy(tx_busy));
 reg check_system=0;
 integer sys_results;
 longint signed input_complete_cycle,first_tile_cycle,last_tile_cycle;
 longint signed sys_start_cycle,sys_cache_cycle,sys_binary_cycle;
 native_profile sys_profile(
   .clk(clk),.en(check_system),
   .start_accept(system_dut.state==system_dut.CORE_START && system_dut.core_start_ready),
   .done(system_dut.core_done),
   .state(system_dut.u_accelerator.native.state),
   .issue(system_dut.u_accelerator.native.issue),
   .issue_index(system_dut.u_accelerator.native.issue_index),
   .chunk(system_dut.u_accelerator.native.k_tile),
   .grid_done(system_dut.u_accelerator.native.grid_done)
 );
 always @(posedge clk) begin
   if(check_system && sys_reset_n) begin
     if(system_dut.accept_token && system_dut.state==system_dut.LOAD_B &&
       system_dut.input_row==inner_k-1 && system_dut.input_col==cols_n-1)
       input_complete_cycle=edge_number();
     if(system_dut.state==system_dut.TILE_LOAD && system_dut.core_load_ready) begin
       if(first_tile_cycle<0) first_tile_cycle=edge_number();
       last_tile_cycle=edge_number();
     end
     if(system_dut.state==system_dut.CORE_START && system_dut.core_start_ready)
       sys_start_cycle=edge_number();
     if(system_dut.state==system_dut.CORE_WAIT && system_dut.core_result_valid) begin
       if(sys_results>=64 || system_dut.core_result_addr!==sys_results[5:0])
         $fatal(1,"System result order");
       if($signed(system_dut.core_result_data)!==golden[sys_results/8][sys_results%8])
         $fatal(1,"System result mismatch index=%0d",sys_results);
       sys_results=sys_results+1;
       if(sys_results==64) sys_cache_cycle=edge_number();
     end
   end
   #1ps;
   if(check_system && sys_reset_n && sys_binary_cycle<0 && system_dut.state==system_dut.HEADER) begin
     if(sys_results!=64) $fatal(1,"Incomplete C before header");
     sys_binary_cycle=edge_number();
   end
 end

 // Check full UART response. Timestamp is END of the final stop bit.
 string expected_reply="";
 integer reply_index=0,bit_id;
 bit reply_armed=0,reply_finished=0;
 realtime reply_end_ns;
 reg [7:0] decoded_byte;
 initial forever begin
   @(negedge fpga_tx);
   if(sys_reset_n) begin
     #(BIT_NS+BIT_NS/2);
     for(bit_id=0;bit_id<8;bit_id=bit_id+1) begin
       decoded_byte[bit_id]=fpga_tx; #(BIT_NS);
     end
     if(fpga_tx!==1'b1) $fatal(1,"UART invalid stop bit");
     #(BIT_NS/2);
     if(!reply_armed) $fatal(1,"Unexpected UART byte %02x",decoded_byte);
     if(reply_index>=expected_reply.len()) $fatal(1,"Extra response byte");
     if(decoded_byte!==expected_reply[reply_index])
       $fatal(1,"%s: reply byte[%0d] expected=0x%02x actual=0x%02x",current_case,reply_index,expected_reply[reply_index],decoded_byte);
     reply_index=reply_index+1;
     if(reply_index==expected_reply.len()) begin
       reply_end_ns=$realtime; reply_finished=1; reply_armed=0;
     end
   end
 end
 task automatic log_cycles(input string label,input longint signed n);
   begin
     if(n<0) $fatal(1,"Missing timing %s",label);
     $display("  %-34s %0d cycles | %0d ns | %0.3f us",label,n,n*20,n/50.0);
   end
 endtask
 task automatic log_time(input string label,input realtime ns);
   begin
     if(ns<0) $fatal(1,"Invalid timing %s",label);
     $display("  %-34s %0.3f ns | %0.3f us | %0.6f ms",label,ns,ns/1000.0,ns/1000000.0);
   end
 endtask
 task automatic begin_case(input string label);
   begin current_case=label;
     $display("\n================================================");
     $display("CASE: %s",label);
     $display("================================================");
   end
 endtask
 task automatic pass_case;
   begin passed_cases=passed_cases+1; $display("RESULT: PASS | %s",current_case); end
 endtask
 // Patterns cover zero, identity, ones, single nonzero, signed,
 // signed16 extremes, mixed boundaries and deterministic random.
 task automatic prepare(input integer m,k,n,pattern,input reg [31:0] seed);
   integer r,c,p;
   longint signed av,bv;
   begin
     rows_m=m; inner_k=k; cols_n=n; rng=seed;
     for(r=0;r<8;r=r+1) for(c=0;c<8;c=c+1) begin a[r][c]=0; b[r][c]=0; end
     for(r=0;r<m;r=r+1) for(c=0;c<k;c=c+1) begin
       case(pattern)
         P_ZERO,P_IDENTITY,P_SIGNED: a[r][c]=(r*5+c*3)%17-8;
         P_ONES:a[r][c]=1;
         P_SINGLE:a[r][c]=(r==2 && c==3)?2:0;
         P_MIN:a[r][c]=-32768;
         P_MAX:a[r][c]=32767;
         P_BOUNDARY:a[r][c]=((r+c)%2)?-32768:32767;
         default:begin rng=rng*32'd1664525+32'd1013904223; a[r][c]=rng[15:0]; end
       endcase
     end
     for(r=0;r<k;r=r+1) for(c=0;c<n;c=c+1) begin
       case(pattern)
         P_ZERO:b[r][c]=0;
         P_IDENTITY:b[r][c]=(r==c)?1:0;
         P_ONES:b[r][c]=1;
         P_SINGLE:b[r][c]=(r==3 && c==5)?3:0;
         P_SIGNED:b[r][c]=(r*7+c*2)%19-9;
         P_MIN:b[r][c]=-32768;
         P_MAX:b[r][c]=32767;
         P_BOUNDARY:b[r][c]=((r+c)%3)?32767:-32768;
         default:begin rng=rng*32'd1664525+32'd1013904223; b[r][c]=rng[15:0]; end
       endcase
     end
     for(r=0;r<8;r=r+1) for(c=0;c<8;c=c+1) begin
       golden[r][c]=0;
       for(p=0;p<8;p=p+1) begin av=a[r][p]; bv=b[p][c]; golden[r][c]=golden[r][c]+av*bv; end
     end
     $display("  A=%0dx%0d B=%0dx%0d pattern=%0d seed=0x%08x",m,k,k,n,pattern,seed);
   end
 endtask
 task automatic reset_accelerator;
   begin
     @(negedge clk); check_accel=0; stall_output=0; load_valid=0; start=0; rst=1;
     repeat(4) @(negedge clk);
     rst=0; @(negedge clk);
   end
 endtask
 task automatic load_one_tile(input integer matrix_id,tile_id);
   integer r,c;
   begin
     @(negedge clk); load_matrix=(matrix_id!=0); load_tile_id=tile_id[1:0];
     for(r=0;r<4;r=r+1) for(c=0;c<4;c=c+1)
       load_tile_data[(4*r+c)*16 +:16]=matrix_id ?
         b[4*(tile_id/2)+r][4*(tile_id%2)+c]:a[4*(tile_id/2)+r][4*(tile_id%2)+c];
     load_valid=1;
     do @(posedge clk); while(!load_ready);
     @(negedge clk); load_valid=0;
   end
 endtask
 task automatic load_all;
   integer m,t;
   begin for(m=0;m<2;m=m+1) for(t=0;t<4;t=t+1) load_one_tile(m,t); end
 endtask
 task automatic pulse_start;
   begin
     @(negedge clk); while(!start_ready) @(negedge clk);
     start=1; @(negedge clk); start=0;
   end
 endtask
 task automatic run_accel_case(input string label,input integer m,k,n,pattern,
   input reg [31:0] seed,input bit apply_stall,extra_start);
   realtime lb,le;
   integer watchdog;
   begin
     begin_case(label); prepare(m,k,n,pattern,seed);
     received=0; stalled_cycles=0; first_valid_cycle=-1;
     first_accept_cycle=-1; last_accept_cycle=-1; was_stalled=0;
     acc_profile.clear(); check_accel=1; stall_output=apply_stall;
     lb=$realtime; load_all(); le=$realtime; pulse_start();
     if(extra_start) begin
       repeat(8) @(negedge clk);
       if(!busy || start_ready) $fatal(1,"Expected busy before extra start");
       start=1; @(negedge clk); start=0;
       $display("  CHECK: extra start during busy was presented");
     end
     watchdog=0;
     while(!done && watchdog<10000) begin @(negedge clk); watchdog=watchdog+1; end
     if(!done || received!=64) $fatal(1,"Accelerator timeout/incomplete C");
     check_accel=0; stall_output=0;
     log_time("TB_INPUT_LOAD_WITH_DRIVER_GAPS",le-lb);
     acc_profile.report("standalone accelerator");
     log_cycles("START_TO_FIRST_VALID",first_valid_cycle-acc_profile.start_tick);
     log_cycles("START_TO_FIRST_ACCEPT",first_accept_cycle-acc_profile.start_tick);
     log_cycles("FIRST_TO_LAST_ACCEPT",last_accept_cycle-first_accept_cycle);
     log_cycles("OUTPUT_STALLED_CYCLES",stalled_cycles);
     $display("  CHECK: all 64 values and addresses match golden"); pass_case();
   end
 endtask
 task automatic arm_reply(input string text);
   begin expected_reply=text; reply_index=0; reply_finished=0; reply_armed=1; end
 endtask
 task automatic wait_reply;
   integer watchdog;
   begin
     watchdog=0;
     while(!reply_finished && watchdog<150000000) begin @(negedge clk); watchdog=watchdog+1; end
     if(!reply_finished) $fatal(1,"UART reply timeout");
     repeat(3) @(negedge clk);
     $display("  CHECK: complete UART response matches, %0d bytes",reply_index);
   end
 endtask
 task automatic send_byte_direct(input reg [7:0] v);
   begin @(negedge clk); byte_rx_data=v; byte_rx_valid=1;
     @(negedge clk); byte_rx_valid=0; end
 endtask
 task automatic send_text_direct(input string text);
   integer p;
   begin for(p=0;p<text.len();p=p+1) send_byte_direct(text[p]); end
 endtask
 task automatic send_byte_uart(input reg [7:0] v);
   integer p;
   begin
     host_rx=0; #(BIT_NS);
     for(p=0;p<8;p=p+1) begin host_rx=v[p]; #(BIT_NS); end
     host_rx=1; #(BIT_NS);
   end
 endtask
 task automatic send_text_uart(input string text);
   integer p;
   begin for(p=0;p<text.len();p=p+1) send_byte_uart(text[p]); end
 endtask
 function automatic string build_request;
   string text; integer r,c;
   begin
     text={$sformatf("M %0d %0d %0d",rows_m,inner_k,cols_n),"\012"};
     for(r=0;r<rows_m;r=r+1) for(c=0;c<inner_k;c=c+1)
       text={text,$sformatf("%0d",$signed(a[r][c])),(c==inner_k-1)?"\012":" "};
     for(r=0;r<inner_k;r=r+1) for(c=0;c<cols_n;c=c+1)
       text={text,$sformatf("%0d",$signed(b[r][c])),(c==cols_n-1)?"\012":" "};
     build_request=text;
   end
 endfunction
 function automatic string build_reply;
   string text; integer r,c;
   begin
     // Explicit CR/LF bytes: avoid the previous $sformatf carriage-return bug.
     text={$sformatf("C %0d %0d",rows_m,cols_n),"\015\012"};
     for(r=0;r<rows_m;r=r+1) begin
       for(c=0;c<cols_n;c=c+1) begin
         text={text,$sformatf("%0d",golden[r][c])};
         if(c!=cols_n-1) text={text," "};
       end
       text={text,"\015\012"};
     end
     build_reply={text,"READY","\015\012"};
   end
 endfunction
 task automatic parser_error_case(input string label,request);
   realtime begin_ns;
   begin
     begin_case(label); serial_mode=0; arm_reply({"ERR","\015\012","READY","\015\012"});
     begin_ns=$realtime; $display("  CHECK: request must be rejected");
     send_text_direct(request); wait_reply();
     log_time("BYTE_REQUEST_TO_UART_REPLY_END",reply_end_ns-begin_ns); pass_case();
   end
 endtask
 task automatic run_system_case(input string label,input integer m,k,n,pattern,
   input reg [31:0] seed,input bit physical_uart,stall_tx);
   string request; realtime operation_begin_ns,wire_input_end_ns,format_begin_ns;
   begin
     begin_case(label); prepare(m,k,n,pattern,seed); serial_mode=physical_uart;
     request=build_request(); sys_results=0;
     input_complete_cycle=-1; first_tile_cycle=-1; last_tile_cycle=-1;
     sys_start_cycle=-1; sys_cache_cycle=-1; sys_binary_cycle=-1;
     sys_profile.clear(); check_system=1; arm_reply(build_reply()); permit_tx=!stall_tx;
     @(negedge clk); operation_begin_ns=$realtime;
     if(physical_uart) send_text_uart(request); else send_text_direct(request);
     wire_input_end_ns=$realtime;
     if(stall_tx) begin
       // Wait until the result is actually available, then stall for 500 clocks.
       // A fixed 500-cycle delay from RX completion could expire before loading.
       while(!sys_tx_valid) @(negedge clk);
       repeat(500) @(negedge clk);
       if(!sys_tx_valid) $fatal(1,"TX response not held during stall");
       permit_tx=1; $display("  CHECK: TX backpressure released");
     end
     wait_reply(); check_system=0;
     if(input_complete_cycle<0 || sys_start_cycle<0 || sys_cache_cycle<0 || sys_binary_cycle<0)
       $fatal(1,"Missing system milestone");
     sys_profile.report("accelerator inside matrix_uart");
     log_cycles("INPUT_DONE_TO_FIRST_TILE_LOAD",first_tile_cycle-input_complete_cycle);
     log_cycles("INPUT_DONE_TO_LAST_TILE_LOAD",last_tile_cycle-input_complete_cycle);
     log_cycles("INPUT_DONE_TO_ACCEL_START",sys_start_cycle-input_complete_cycle);
     log_cycles("INPUT_DONE_TO_64_C_IN_RAM",sys_cache_cycle-input_complete_cycle);
     log_cycles("POST_INPUT_MATRIX_BINARY_READY",sys_binary_cycle-input_complete_cycle);
     format_begin_ns=sys_binary_cycle*20-10;
     log_time("ASCII_AND_UART_REPLY",reply_end_ns-format_begin_ns);
     log_time("POST_INPUT_TO_REPLY_COMPLETE",reply_end_ns-(input_complete_cycle*20-10));
     if(physical_uart) begin
       log_time("HOST_UART_REQUEST_WIRE_TIME",wire_input_end_ns-operation_begin_ns);
       log_time("TOTAL_OPERATION_UART_INCLUDED",reply_end_ns-operation_begin_ns);
     end else log_time("TOTAL_DIRECT_RX_UART_TX",reply_end_ns-operation_begin_ns);
     $display("  CHECK: 64 accelerator results + complete ASCII reply"); pass_case();
   end
 endtask
 integer random_case;
 initial begin
   $timeformat(-9,3," ns",12);
   if($test$plusargs("waves")) begin $dumpfile("build/timing/tb_matmul_full.vcd"); $dumpvars(0,tb_matmul_full); end
   $display("MATRIX VERIFICATION: 50 MHz, signed16 -> signed35");
   $display("ARCHITECTURE: 16 concurrent 2x2 grids, 15 DSP-preferred + 1 logic-preferred multipliers");
   $display("All timing is simulated hardware time; physical mapping requires Quartus.");
   reset_accelerator();
   // 01: B=0 => C=0.
   run_accel_case("01_ZERO",8,8,8,P_ZERO,1,0,0);
   // 02: B=I => C=A; catches row/column mapping errors.
   run_accel_case("02_IDENTITY",8,8,8,P_IDENTITY,2,0,0);
   // 03: all ones => every C element is 8.
   run_accel_case("03_ONES",8,8,8,P_ONES,3,0,0);
   // 04: A[2][3]=2, B[3][5]=3 => only C[2][5]=6.
   run_accel_case("04_SINGLE_ELEMENT",8,8,8,P_SINGLE,4,0,0);
   // 05: signed products and sign extension.
   run_accel_case("05_SIGNED",8,8,8,P_SIGNED,5,0,0);
   // 06: -32768 throughout => C=8589934592 (requires signed35).
   run_accel_case("06_MIN_SIGNED",8,8,8,P_MIN,6,0,0);
   // 07: positive input boundary.
   run_accel_case("07_MAX_SIGNED",8,8,8,P_MAX,7,0,0);
   // 08: mixed signed extrema.
   run_accel_case("08_MIXED_BOUNDARIES",8,8,8,P_BOUNDARY,8,0,0);
   // 09..12: same workloads as the previous architecture.
   // Padding is performed by TB here, not by matrix_uart.
   run_accel_case("09_SIZE_1",1,1,1,P_SIGNED,9,0,0);
   run_accel_case("10_TILE_BOUNDARY_4",4,4,4,P_RANDOM,10,0,0);
   run_accel_case("11_CROSS_TILE_5",5,5,5,P_RANDOM,11,0,0);
   run_accel_case("12_RECTANGULAR",3,5,7,P_SIGNED,12,0,0);
   // 13: stall result_ready; valid/address/data must remain stable.
   run_accel_case("13_OUTPUT_BACKPRESSURE",8,8,8,P_RANDOM,13,1,0);
   // 14: extra start while busy must not restart computation.
   run_accel_case("14_START_WHILE_BUSY",8,8,8,P_RANDOM,14,0,1);
   // Consecutive full-range signed16 random jobs without reset.
   for(random_case=0;random_case<4;random_case=random_case+1)
     run_accel_case($sformatf("RANDOM_%0d",random_case),8,8,8,P_RANDOM,32'h12340000+random_case,0,0);
   // Incomplete load: only one tile, start must be refused.
   begin_case("START_BEFORE_ALL_TILES"); reset_accelerator(); prepare(8,8,8,P_SIGNED,20);
   load_one_tile(0,0);
   while(!load_ready) @(negedge clk); // adapter must finish serializing first
   @(negedge clk); start=1;
   repeat(4) begin @(negedge clk); if(start_ready || busy || done || result_valid) $fatal(1,"Incomplete input accepted"); end
   start=0; pass_case();
   // Abort a running operation, then reload and verify recovery.
   begin_case("RESET_DURING_COMPUTE"); reset_accelerator(); prepare(8,8,8,P_RANDOM,21);
   load_all(); pulse_start(); repeat(12) @(negedge clk);
   if(!busy) $fatal(1,"Expected busy before reset");
   reset_accelerator();
   if(busy || done || result_valid || start_ready) $fatal(1,"Invalid reset state"); pass_case();
   run_accel_case("RECOVERY_AFTER_RESET",8,8,8,P_RANDOM,22,0,0);
   // System startup READY; all responses are checked over physical TX.
   begin_case("SYSTEM_INITIAL_READY"); arm_reply({"READY","\015\012"});
   @(negedge clk); sys_reset_n=1; wait_reply(); pass_case();
   // Invalid dimensions, overflow, invalid character and sign-only token.
   parser_error_case("PARSER_DIMENSION_ZERO","M 0\n");
   parser_error_case("PARSER_DIMENSION_TOO_LARGE","M 9\n");
   parser_error_case("PARSER_NEGATIVE_DIMENSION","M -1\n");
   parser_error_case("PARSER_POSITIVE_OVERFLOW","M 1 1 1\n32768\n");
   parser_error_case("PARSER_NEGATIVE_OVERFLOW","M 1 1 1\n-32769\n");
   parser_error_case("PARSER_INVALID_CHARACTER","M 1 1 1\nx");
   parser_error_case("PARSER_SIGN_WITHOUT_DIGITS","M 1 1 1\n+\n");
   // Hold TX ready low while parsing/computing, then release it.
   run_system_case("SYSTEM_TX_BACKPRESSURE",2,2,2,P_SIGNED,30,0,1);
   if(!$test$plusargs("quick")) begin
     // FINAL 1: UART bit-level RX and TX, full 8x8 signed workload.
     run_system_case("FINAL_1_UART_8x8",8,8,8,P_SIGNED,31,1,0);
     // FINAL 2: smaller matrix after 8x8, no reset: tests actual UART-layer padding.
     run_system_case("FINAL_2_UART_RECTANGULAR_AFTER_8x8",3,5,7,P_SIGNED,32,1,0);
   end else $display("SKIP: final two physical-UART cases (+quick)");
   $display("\nALL TESTS PASS | total cases=%0d",passed_cases); $finish;
 end
 initial begin #(64'd20000000000); $fatal(1,"GLOBAL TIMEOUT | %s",current_case); end
endmodule
`default_nettype wire
__MATMUL_FILE_019__
chmod 664 -- tb/tb_matmul_full.sv

cat > README.md <<'__MATMUL_FILE_020__'
# Matrix 8x8: 15 DSP-preferred + 1 logic-preferred multiplier

This is the supplied BRAM_ACC native architecture, integrated with the previous
50 MHz Cyclone IV board wrapper, UART ASCII protocol and Python GUI.

The native engine is a 4x4 array of 2x2 output grids, each with one shared MAC.
It has 16 concurrent multipliers, with 15 marked DSP and G33 marked logic.
There are four k-chunks. This is NOT a one-multiplier sequential baseline.
Actual physical multiplier / M9K counts and board fit require Quartus reports.

## Run

From anywhere: `bash /path/to/project/tb/run.sh`.
From the project root: `bash tb/run.sh`.
From tb/: `bash run.sh`.

Modes:
- full (default): 32 cases including the final two physical UART cases.
- quick: 30 cases; explicitly skips the final two physical RX cases.
- waves: full suite and build/timing/tb_matmul_full.vcd.
- native: retained original native-core regression (DATA_W=16).

Requirements: Bash, Icarus Verilog with SystemVerilog support, vvp, tee.
Log: build/timing/matmul_full.log; compiler log: build/timing/compile.log.
Original native regression log: build/timing/native.log.

The top-level testbench and aggregate log labels match the previous project.
Component rows use the TRUE native state names and GRID[r,c] CHUNK_k timings.
Do not rename the 16 grids / 4 chunks as four cores / two waves.

## Timing definitions

- ACCEL_START_TO_DONE: native accepted start to done after 64 output handshakes.
  Excludes input loading; includes native memory fetch, arithmetic and output.
- TB_INPUT_LOAD_WITH_DRIVER_GAPS: driver task time, includes adapter/driver waits.
- INPUT_DONE_TO_ACCEL_START: parser acceptance of final B delimiter to start;
  includes UART-layer packing AND tile-to-scalar adapter serialization.
- INPUT_DONE_TO_LAST_TILE_LOAD ends when the LAST TILE IS ACCEPTED by the adapter,
  not when its final scalar has been written. Use INPUT_DONE_TO_ACCEL_START to
  include completion of all native writes.
- POST_INPUT_MATRIX_BINARY_READY: final B delimiter accepted by parser to C ready.
- ASCII_AND_UART_REPLY: binary ready to end of final READY stop bit. Formatting
  and serial transmission overlap / interleave; do not add component durations.
- TOTAL_OPERATION_UART_INCLUDED: first input start bit to final READY stop-bit end.

UART RX publishes at mid stop bit. The parser-complete milestone therefore
precedes the end of the final input frame on the wire. Simulated UART is 5208
clock/bit at 50 MHz (about 9600.614 baud), matching supplied RTL.
All timing is simulated hardware latency, not simulator wall-clock time.

## Board project

Open matmul.qpf; top is matmul, device EP4CE6E22C8; clock constraint 20 ns.
UART pins and active-low board controls are inherited from the previous project.
Compile and inspect Fitter / TimeQuest before claiming fit or 50 MHz operation.
No new hardware testing or power results are implied by simulation.

The tile adapter changes the load interface only: four native compute RTL files
retain their algorithm and pipeline. The adapter serializes each 256-bit tile
into sixteen native scalar writes. It also handles reset and load/start priority.

The GUI protocol is unchanged: READY, M m k n, A/B decimal values, C m n, READY.
Input signed16, output signed35, dimensions 1..8 via UART-layer zero-padding.
RX while computing/output is dropped by supplied matrix_uart; wait for READY.

The original native testbench is retained under tb/reference. Old result logs
from the supplied generator are deliberately excluded: they are not run evidence
for this integration. reference/ contains original documentation and collateral;
its old relative scripts are for provenance, use tb/run.sh for this project.

## Comparison limits

Use identical work, clock, handshake conditions and timing endpoints across both
projects. Post-input system times include different loading architectures;
ACCEL_START_TO_DONE isolates the native compute engine plus result stream.
FPGA resource comparison should distinguish native engine from full board top.

## Validation of this generated revision

SystemVerilog syntax/elaboration checks passed for the full suite and retained
native regression. The full 32-case integration suite was compiled and run with
Verilator's timing simulation: ALL TESTS PASS, including TX backpressure and
both bit-level UART cases. Native engine latency was 116 clocks = 2.320 us at
50 MHz (no result stall). Icarus is the provided runner; that particular runner
has not been executed in the generation environment. Quartus/board not run.
__MATMUL_FILE_020__
chmod 777 -- README.md

cat > UART_MATRIX_EXAMPLE.md <<'__MATMUL_FILE_021__'
# Ví dụ copy/paste: nhân hai ma trận 8×8 qua UART

Ví dụ này dùng A chứa các số 1–64 và B là ma trận đơn vị. Vì C = A×B = A,
bạn có thể đối chiếu kết quả ngay. Tất cả số nhập đều thuộc miền số nguyên
có dấu 16 bit mà project hỗ trợ.

1. Nếu chưa nạp phiên bản có mode ma trận, mở `matmul.qpf`, top-level
   `matmul`, biên dịch rồi nạp `output_files/matmul.sof` bằng USB-Blaster/JTAG.
   Xem hướng dẫn đầy đủ trong [README.md](README.md).
2. Kiểm tra dây: FPGA TX **PIN_114 / P1 chân 7 → RX adapter**;
   FPGA RX **PIN_24 / P1 chân 34 ← TX adapter**; nối chung GND.
   Dùng adapter UART TTL 3.3 V.
3. Mở cổng COM/tty của adapter trong terminal serial. Chọn **9600 baud,
   8 data bits, no parity, 1 stop bit, flow control None**. Gửi dạng
   **Text/ASCII**. Enter có thể gửi CR, LF hoặc CRLF. Nếu dùng PuTTY,
   đặt Local line editing = Force off; có thể bật Local echo = Force on
   để xem dữ liệu mình dán. FPGA không echo dữ liệu nhập.
4. Đặt **DIP1 OFF, DIP2 OFF, DIP3 ON**. Nhấn rồi nhả RESET khi terminal
   đã mở. LED nhỏ PIN_85 sáng; toàn bộ LED 7 đoạn tắt. Chờ dòng `READY`.
5. Copy **toàn bộ khối dưới đây một lần**, dán vào vùng gửi dữ liệu của
   terminal serial, rồi nhấn **Enter sau số cuối**. Nếu terminal có hộp
   soạn dữ liệu riêng, chọn gửi Text/ASCII và gửi nguyên khối kèm xuống
   dòng cuối. Không cần gõ lại từng số hoặc nhấn Enter cho từng hàng.

```text
M 8 8 8
1 2 3 4 5 6 7 8
9 10 11 12 13 14 15 16
17 18 19 20 21 22 23 24
25 26 27 28 29 30 31 32
33 34 35 36 37 38 39 40
41 42 43 44 45 46 47 48
49 50 51 52 53 54 55 56
57 58 59 60 61 62 63 64
1 0 0 0 0 0 0 0
0 1 0 0 0 0 0 0
0 0 1 0 0 0 0 0
0 0 0 1 0 0 0 0
0 0 0 0 1 0 0 0
0 0 0 0 0 1 0 0
0 0 0 0 0 0 1 0
0 0 0 0 0 0 0 1
```

`M 8 8 8` khai báo kích thước. Tám dòng tiếp theo là A, tám dòng cuối là B.
Không gửi thêm chữ A/B, dấu phẩy hoặc dấu bao quanh khối Markdown.
Nếu thao tác paste đã gửi cả xuống dòng cuối, FPGA tự bắt đầu tính ngay;
không cần nhấn thêm Enter hoặc gửi lệnh RUN.

6. Chờ FPGA trả kết quả dưới đây. Nếu bật local echo, dữ liệu bạn vừa
   dán cũng xuất hiện trên terminal; kết quả FPGA bắt đầu bằng `C 8 8`.

```text
C 8 8
1 2 3 4 5 6 7 8
9 10 11 12 13 14 15 16
17 18 19 20 21 22 23 24
25 26 27 28 29 30 31 32
33 34 35 36 37 38 39 40
41 42 43 44 45 46 47 48
49 50 51 52 53 54 55 56
57 58 59 60 61 62 63 64
READY
```

7. Đợi `READY` cuối cùng rồi mới dán phép nhân tiếp theo. Khi muốn thay
   dữ liệu nhưng giữ kích thước 8×8, sửa 64 số của A và 64 số của B trong
   khối gửi, vẫn giữ đúng thứ tự từng hàng và miền **−32768…32767**.

Nếu chưa thấy `READY` ban đầu, kiểm tra cổng serial, DIP3 và phiên bản SOF;
nhấn/nhả RESET khi terminal đang mở để nhận lại thông báo. Nếu thấy `ERR`
rồi `READY`, copy lại nguyên khối dữ liệu. Nếu đang nhập dở và chưa có
kết quả, có thể gửi lại cả khối bắt đầu bằng `M` để bắt đầu lại.

Đây là dữ liệu mẫu và kết quả toán học mong đợi; chưa chạy trên board.
Byte gửi khi FPGA đang tính hoặc xuất kết quả sẽ bị bỏ qua, nên luôn chờ `READY`.
__MATMUL_FILE_021__
chmod 777 -- UART_MATRIX_EXAMPLE.md

cat > matmul.qpf <<'__MATMUL_FILE_022__'
QUARTUS_VERSION = "21.1"
PROJECT_REVISION = "matmul"
__MATMUL_FILE_022__
chmod 777 -- matmul.qpf

cat > matmul.qsf <<'__MATMUL_FILE_023__'
# Board pinout/device settings: ../../Altera-Cyclone-IV-board-V3.0/cyclone_iv_board_v3.qsf
# Used ports only; board key_n[0..2] are named dip1_n/dip2_n/dip3_n here.
# UART TX matches FPGA-UART-TX/PIN_114; RX uses board ext_clk_in/PIN_24.
# Assignments are embedded so the project remains standalone.
set_global_assignment -name TOP_LEVEL_ENTITY matmul
set_global_assignment -name ORIGINAL_QUARTUS_VERSION 21.1.0
set_global_assignment -name PROJECT_OUTPUT_DIRECTORY output_files
set_global_assignment -name STRATIX_DEVICE_IO_STANDARD "3.3-V LVTTL"
set_global_assignment -name SYSTEMVERILOG_FILE rtl/matmul.sv
set_global_assignment -name SYSTEMVERILOG_FILE rtl/uart_tx.sv
set_global_assignment -name SYSTEMVERILOG_FILE rtl/uart_rx.sv
set_global_assignment -name SYSTEMVERILOG_FILE rtl/sevenseg_scan.sv
set_global_assignment -name SYSTEMVERILOG_FILE rtl/matrix_uart.sv
set_global_assignment -name SYSTEMVERILOG_FILE rtl/accelerator/matmul8x8_top.sv
set_global_assignment -name SDC_FILE matmul.sdc

# Device and I/O assignments taken from the board QSF.
# Bus targets use native QSF syntax, as in the vendor .qsf examples.
set_global_assignment -name FAMILY "Cyclone IV E"
set_global_assignment -name DEVICE EP4CE6E22C8
set_global_assignment -name RESERVE_ALL_UNUSED_PINS "AS INPUT TRI-STATED"
set_global_assignment -name RESERVE_ALL_UNUSED_PINS_WEAK_PULLUP "AS INPUT TRI-STATED"
set_global_assignment -name CYCLONEII_RESERVE_NCEO_AFTER_CONFIGURATION "USE AS REGULAR IO"
set_global_assignment -name ENABLE_INIT_DONE_OUTPUT OFF
set_global_assignment -name ENABLE_DEVICE_WIDE_RESET OFF
set_global_assignment -name ENABLE_DEVICE_WIDE_OE OFF
set_location_assignment PIN_23 -to clk_50mhz
set_instance_assignment -name IO_STANDARD "3.3-V LVTTL" -to clk_50mhz
set_location_assignment PIN_25 -to reset_n
set_instance_assignment -name IO_STANDARD "3.3-V LVTTL" -to reset_n
set_location_assignment PIN_88 -to dip1_n
set_instance_assignment -name IO_STANDARD "3.3-V LVTTL" -to dip1_n
set_location_assignment PIN_89 -to dip2_n
set_instance_assignment -name IO_STANDARD "3.3-V LVTTL" -to dip2_n
set_location_assignment PIN_90 -to dip3_n
set_instance_assignment -name IO_STANDARD "3.3-V LVTTL" -to dip3_n
set_location_assignment PIN_87 -to led_n[0]
set_instance_assignment -name IO_STANDARD "3.3-V LVTTL" -to led_n[0]
set_location_assignment PIN_86 -to led_n[1]
set_instance_assignment -name IO_STANDARD "3.3-V LVTTL" -to led_n[1]
set_location_assignment PIN_85 -to led_n[2]
set_instance_assignment -name IO_STANDARD "3.3-V LVTTL" -to led_n[2]
set_location_assignment PIN_84 -to led_n[3]
set_instance_assignment -name IO_STANDARD "3.3-V LVTTL" -to led_n[3]
set_location_assignment PIN_133 -to digit_n[0]
set_instance_assignment -name IO_STANDARD "3.3-V LVTTL" -to digit_n[0]
set_location_assignment PIN_135 -to digit_n[1]
set_instance_assignment -name IO_STANDARD "3.3-V LVTTL" -to digit_n[1]
set_location_assignment PIN_136 -to digit_n[2]
set_instance_assignment -name IO_STANDARD "3.3-V LVTTL" -to digit_n[2]
set_location_assignment PIN_137 -to digit_n[3]
set_instance_assignment -name IO_STANDARD "3.3-V LVTTL" -to digit_n[3]
set_location_assignment PIN_128 -to seg_n[0]
set_instance_assignment -name IO_STANDARD "3.3-V LVTTL" -to seg_n[0]
set_location_assignment PIN_121 -to seg_n[1]
set_instance_assignment -name IO_STANDARD "3.3-V LVTTL" -to seg_n[1]
set_location_assignment PIN_125 -to seg_n[2]
set_instance_assignment -name IO_STANDARD "3.3-V LVTTL" -to seg_n[2]
set_location_assignment PIN_129 -to seg_n[3]
set_instance_assignment -name IO_STANDARD "3.3-V LVTTL" -to seg_n[3]
set_location_assignment PIN_132 -to seg_n[4]
set_instance_assignment -name IO_STANDARD "3.3-V LVTTL" -to seg_n[4]
set_location_assignment PIN_126 -to seg_n[5]
set_instance_assignment -name IO_STANDARD "3.3-V LVTTL" -to seg_n[5]
set_location_assignment PIN_124 -to seg_n[6]
set_instance_assignment -name IO_STANDARD "3.3-V LVTTL" -to seg_n[6]
set_location_assignment PIN_127 -to seg_n[7]
set_instance_assignment -name IO_STANDARD "3.3-V LVTTL" -to seg_n[7]
# TX matches UART_TX.qsf: P1 contact 7, also feeding the MAX3232 T1IN input.
set_location_assignment PIN_114 -to uart_tx
set_instance_assignment -name IO_STANDARD "3.3-V LVTTL" -to uart_tx
# P1 contact 34: CLK2 is input-only and is used here as UART data input.
set_location_assignment PIN_24 -to uart_rx
set_instance_assignment -name IO_STANDARD "3.3-V LVTTL" -to uart_rxset_global_assignment -name SYSTEMVERILOG_FILE rtl/accelerator/tiled_bram_bank.sv
set_global_assignment -name SYSTEMVERILOG_FILE rtl/accelerator/grid_accum_bram.sv
set_global_assignment -name SYSTEMVERILOG_FILE rtl/accelerator/pe_grid2x2_1mac_mixed.sv
set_global_assignment -name SYSTEMVERILOG_FILE rtl/accelerator/matmul8x8_15dsp_1logic.sv
set_global_assignment -name ALLOW_ANY_RAM_SIZE_FOR_RECOGNITION ON
__MATMUL_FILE_023__
chmod 777 -- matmul.qsf

cat > matmul.sdc <<'__MATMUL_FILE_024__'
create_clock -name clk_50mhz -period 20.000 [get_ports {clk_50mhz}]
derive_clock_uncertainty

# Only the external asynchronous paths into the synchronizers are excluded.
# Stage-to-stage paths and synchronized reset distribution remain timed.
set_false_path -from [get_ports {reset_n}] -to [get_registers {*reset_meta *reset_sync}]
set_false_path -from [get_ports {dip1_n dip2_n dip3_n}] -to [get_registers {*dip_meta*}]
set_false_path -from [get_ports {uart_rx}] -to [get_registers {*u_rx|rx_meta}]

# LEDs have no capture clock; UART is sampled by an independent PC clock.
# These exceptions end at output pads, leaving all internal paths timed.
set_false_path -to [get_ports {uart_tx led_n[*] digit_n[*] seg_n[*]}]
__MATMUL_FILE_024__
chmod 777 -- matmul.sdc

cat > matrix_gui.py <<'__MATMUL_FILE_025__'
#!/usr/bin/env python3
"""PyQt5 UART client for matmul: Python reference and FPGA result comparison."""

import re
import sys
import time


def parse_matrix(text, rows, cols, name):
    lines = [line.split() for line in text.splitlines() if line.strip()]
    if len(lines) != rows:
        raise ValueError(f"{name}: cần {rows} hàng, đang có {len(lines)} hàng.")
    matrix = []
    for r, tokens in enumerate(lines, 1):
        if len(tokens) != cols:
            raise ValueError(f"{name}, hàng {r}: cần {cols} số, đang có {len(tokens)} số.")
        values = []
        for c, token in enumerate(tokens, 1):
            if not re.fullmatch(r"[+-]?[0-9]+", token):
                raise ValueError(f"{name}[{r},{c}]: cần số nguyên thập phân.")
            value = int(token)
            if not -32768 <= value <= 32767:
                raise ValueError(f"{name}[{r},{c}]: số phải thuộc -32768…32767.")
            values.append(value)
        matrix.append(values)
    return matrix


def multiply(a, b):
    return [[sum(a[r][k] * b[k][c] for k in range(len(b)))
             for c in range(len(b[0]))] for r in range(len(a))]


def format_matrix(matrix):
    return "\n".join(" ".join(str(value) for value in row) for row in matrix)


def encode_request(a, b):
    header = f"M {len(a)} {len(b)} {len(b[0])}\n"
    return (header + format_matrix(a) + "\n" + format_matrix(b) + "\n").encode("ascii")


class ResultParser:
    """Accumulate fragmented UART bytes; accept a result only at final READY."""

    def __init__(self):
        self.reset()

    def reset(self):
        self.buffer = bytearray()
        self.expected_shape = None
        self.shape = None
        self.rows = []
        self.syncing = False
        self.sync_error_seen = False

    def synchronize(self):
        self.reset()
        self.syncing = True

    def begin(self, rows, cols):
        self.reset()
        self.expected_shape = (rows, cols)

    def feed(self, data):
        self.buffer.extend(data)
        if len(self.buffer) > 4096:
            raise ValueError("RX quá dài, không có kết quả hợp lệ. Kiểm tra DIP3 và baud rate.")
        events = []
        while b"\n" in self.buffer:
            line, _, remaining = self.buffer.partition(b"\n")
            self.buffer = bytearray(remaining)
            line = line.rstrip(b"\r").decode("ascii").strip()
            if not line:
                continue
            if self.syncing:
                # M 0 intentionally rejects a zero dimension: its reply is ERR then READY.
                if line == "ERR":
                    self.sync_error_seen = True
                elif line == "READY" and self.sync_error_seen:
                    self.syncing = False
                    events.append(("ready", None))
                continue
            if line == "READY":
                if self.expected_shape is not None:
                    if self.shape is None or len(self.rows) != self.shape[0]:
                        raise ValueError("FPGA gửi READY khi kết quả chưa đủ; phép tính có thể đã bị reset.")
                    events.append(("result", self.rows))
                self.expected_shape = None
                self.shape = None
                self.rows = []
                events.append(("ready", None))
            elif line == "ERR":
                self.expected_shape = None
                self.shape = None
                self.rows = []
                events.append(("error", "FPGA trả ERR: dữ liệu bị từ chối."))
            elif line.startswith("C"):
                match = re.fullmatch(r"C\s+([1-8])\s+([1-8])", line)
                if not match or self.expected_shape is None or self.shape is not None:
                    raise ValueError("Header kết quả không hợp lệ hoặc không thuộc phép tính đang chờ.")
                self.shape = (int(match[1]), int(match[2]))
                if self.shape != self.expected_shape:
                    raise ValueError(f"Kích thước FPGA trả {self.shape}, cần {self.expected_shape}.")
            else:
                if self.shape is None or len(self.rows) >= self.shape[0]:
                    raise ValueError("Dữ liệu RX ngoài kết quả ma trận. Bật DIP3 rồi nhấn RESET.")
                tokens = line.split()
                if len(tokens) != self.shape[1] or any(
                    not re.fullmatch(r"[+-]?[0-9]{1,11}", token) for token in tokens
                ):
                    raise ValueError("Hàng kết quả FPGA sai số cột hoặc chứa ký tự không hợp lệ.")
                row = [int(token) for token in tokens]
                if any(not -(1 << 34) <= value < (1 << 34) for value in row):
                    raise ValueError("Kết quả FPGA vượt miền số nguyên có dấu 35 bit.")
                self.rows.append(row)
        return events


def self_check():
    a = parse_matrix("1 2\n3 4", 2, 2, "A")
    b = parse_matrix("5 6\n7 8", 2, 2, "B")
    assert multiply(a, b) == [[19, 22], [43, 50]]
    assert encode_request(a, b) == b"M 2 2 2\n1 2\n3 4\n5 6\n7 8\n"
    assert multiply([[-32768] * 8 for _ in range(8)],
                    [[-32768] * 8 for _ in range(8)]) == [[8589934592] * 8 for _ in range(8)]
    assert multiply([[1, -2, 3]], [[4], [5], [-6]]) == [[-24]]
    for invalid in ("32768", "-32769", "1.5", "1 2", ""):
        try:
            parse_matrix(invalid, 1, 1, "A")
        except ValueError:
            continue
        raise AssertionError(f"Accepted invalid matrix: {invalid!r}")
    parser = ResultParser()
    assert parser.feed(b"REA") == []
    assert parser.feed(b"DY\r\n") == [("ready", None)]
    parser.begin(2, 2)
    events = []
    for byte in b"C 2 2\r\n19 22\r\n43 50\r\nREADY\r\n":
        events.extend(parser.feed(bytes([byte])))
    assert events == [("result", [[19, 22], [43, 50]]), ("ready", None)]
    parser.begin(1, 2)
    assert parser.feed(b"C 1 2\n-8589672448 8589934592\nREADY\n")[0] == (
        "result", [[-8589672448, 8589934592]])
    for reply in (b"C 1 2\n", b"READY\n", b"C 1 1\n1.5\n",
                  b"C 1 1\n17179869184\n", b"C 1 1\n1\n2\n"):
        parser.begin(1, 1)
        try:
            parser.feed(reply)
        except ValueError:
            continue
        raise AssertionError(f"Accepted invalid reply: {reply!r}")
    parser.begin(1, 1)
    assert parser.feed(b"ERR\r\nREADY\r\n") == [
        ("error", "FPGA trả ERR: dữ liệu bị từ chối."), ("ready", None)]
    parser.synchronize()
    assert parser.feed(b"READY\r\nC 1 1\r\n123\r\nREADY\r\nER") == []
    assert parser.syncing
    assert parser.feed(b"R\r\nREA") == []
    assert parser.feed(b"DY\r\n") == [("ready", None)]
    assert not parser.syncing
    parser.begin(1, 1)
    assert parser.feed(b"C 1 1\n0\nREADY\n") == [("result", [[0]]), ("ready", None)]
    print("PASS: matrix validation, signed multiplication, UART framing and result parser.")


def main():
    if sys.argv[1:] == ["--self-test"]:
        self_check()
        return 0
    try:
        import serial
        from serial.tools import list_ports
        from PyQt5.QtCore import Qt, QTimer
        from PyQt5.QtGui import QFontDatabase
        from PyQt5.QtWidgets import (
            QApplication, QComboBox, QGroupBox, QHBoxLayout, QLabel,
            QMainWindow, QMessageBox, QPlainTextEdit, QPushButton,
            QSpinBox, QVBoxLayout, QWidget,
        )
    except ImportError as exc:
        print(f"Thiếu thư viện: {exc}\nCài bằng: python3 -m pip install -r requirements-gui.txt",
              file=sys.stderr)
        return 1

    class MatrixWindow(QMainWindow):
        def __init__(self):
            super().__init__()
            self.setWindowTitle("Nhân ma trận UART — Python / FPGA")
            self.resize(1050, 800)
            self.serial_port = None
            self.parser = ResultParser()
            self.ready = False
            self.pending = False
            self.tx_queue = b""
            self.deadline = 0.0
            self.expected = None

            root = QWidget()
            self.setCentralWidget(root)
            layout = QVBoxLayout(root)
            connection = QHBoxLayout()
            self.port_box = QComboBox()
            self.port_box.setEditable(True)
            self.port_box.setMinimumWidth(200)
            self.refresh_button = QPushButton("Quét cổng")
            self.connect_button = QPushButton("Kết nối")
            self.sync_button = QPushButton("Đồng bộ FPGA")
            connection.addWidget(QLabel("Cổng UART:"))
            connection.addWidget(self.port_box, 1)
            connection.addWidget(self.refresh_button)
            connection.addWidget(self.connect_button)
            connection.addWidget(self.sync_button)
            connection.addWidget(QLabel("9600 baud · 8N1 · Flow control None"))
            layout.addLayout(connection)
            layout.addWidget(QLabel(
                "Bật riêng DIP3; LED nhỏ PIN_85 sáng, LED 7 đoạn tắt. "
                "Ứng dụng tự đồng bộ sau khi kết nối; có thể bấm Đồng bộ FPGA để thử lại."))
            self.status = QLabel("Chưa kết nối. Có thể tính bằng Python khi chưa có board.")
            self.status.setWordWrap(True)
            layout.addWidget(self.status)

            dimensions = QHBoxLayout()
            self.m, self.k, self.n = QSpinBox(), QSpinBox(), QSpinBox()
            for label, spin in (("Hàng A (m)", self.m), ("Cột A / hàng B (k)", self.k),
                                ("Cột B (n)", self.n)):
                spin.setRange(1, 8)
                spin.setValue(2)
                dimensions.addWidget(QLabel(label))
                dimensions.addWidget(spin)
            self.sample2 = QPushButton("Mẫu 2×2")
            self.sample8 = QPushButton("Mẫu 8×8")
            dimensions.addWidget(self.sample2)
            dimensions.addWidget(self.sample8)
            layout.addLayout(dimensions)

            self.a_text, self.b_text = QPlainTextEdit(), QPlainTextEdit()
            self.python_text, self.fpga_text = QPlainTextEdit(), QPlainTextEdit()
            self.python_text.setReadOnly(True)
            self.fpga_text.setReadOnly(True)
            self.a_group = QGroupBox()
            self.b_group = QGroupBox()
            input_row = QHBoxLayout()
            output_row = QHBoxLayout()
            for group, editor, row in (
                (self.a_group, self.a_text, input_row),
                (self.b_group, self.b_text, input_row),
                (QGroupBox("C = A×B — Python"), self.python_text, output_row),
                (QGroupBox("C = A×B — FPGA"), self.fpga_text, output_row),
            ):
                box = QVBoxLayout(group)
                editor.setFont(QFontDatabase.systemFont(QFontDatabase.FixedFont))
                editor.setLineWrapMode(QPlainTextEdit.NoWrap)
                box.addWidget(editor)
                row.addWidget(group)
            layout.addWidget(QLabel("Mỗi hàng một dòng; cách các số bằng dấu cách hoặc Tab. "
                                    "Phần tử: -32768…32767."))
            layout.addLayout(input_row, 2)
            actions = QHBoxLayout()
            self.python_button = QPushButton("Tính Python")
            self.send_button = QPushButton("Gửi FPGA và đối chiếu")
            actions.addWidget(self.python_button)
            actions.addWidget(self.send_button)
            layout.addLayout(actions)
            layout.addLayout(output_row, 2)
            self.comparison = QLabel("Chưa đối chiếu.")
            self.comparison.setWordWrap(True)
            layout.addWidget(self.comparison)
            self.log = QPlainTextEdit()
            self.log.setReadOnly(True)
            self.log.setMaximumBlockCount(300)
            self.log.setMaximumHeight(150)
            layout.addWidget(QLabel("Nhật ký UART:"))
            layout.addWidget(self.log)

            self.refresh_button.clicked.connect(self.refresh_ports)
            self.connect_button.clicked.connect(self.toggle_connection)
            self.sync_button.clicked.connect(self.synchronize_fpga)
            self.python_button.clicked.connect(self.calculate)
            self.send_button.clicked.connect(self.send_request)
            self.sample2.clicked.connect(lambda: self.load_sample(2))
            self.sample8.clicked.connect(lambda: self.load_sample(8))
            for editor in (self.a_text, self.b_text):
                editor.textChanged.connect(self.input_changed)
            for spin in (self.m, self.k, self.n):
                spin.valueChanged.connect(self.input_changed)
            self.timer = QTimer(self)
            self.timer.timeout.connect(self.poll_serial)
            self.timer.start(20)
            self.refresh_ports()
            self.load_sample(2)
            self.update_controls()

        def refresh_ports(self):
            current = self.port_box.currentText().strip()
            self.port_box.clear()
            try:
                for port in sorted(list_ports.comports()):
                    self.port_box.addItem(port.device)
                    self.port_box.setItemData(self.port_box.count() - 1, port.description, Qt.ToolTipRole)
            except (OSError, serial.SerialException) as exc:
                self.status.setText(f"Không quét được cổng: {exc}")
            if current:
                self.port_box.setCurrentText(current)

        def input_changed(self):
            self.a_group.setTitle(f"A — {self.m.value()}×{self.k.value()}")
            self.b_group.setTitle(f"B — {self.k.value()}×{self.n.value()}")
            self.python_text.clear()
            self.fpga_text.clear()
            self.comparison.setText("Dữ liệu đã thay đổi; chưa đối chiếu.")

        def load_sample(self, size):
            for spin in (self.m, self.k, self.n):
                spin.setValue(size)
            if size == 2:
                a, b = [[1, 2], [3, 4]], [[5, 6], [7, 8]]
            else:
                a = [[r * size + c + 1 for c in range(size)] for r in range(size)]
                b = [[int(r == c) for c in range(size)] for r in range(size)]
            self.a_text.setPlainText(format_matrix(a))
            self.b_text.setPlainText(format_matrix(b))

        def calculate(self):
            try:
                a = parse_matrix(self.a_text.toPlainText(), self.m.value(), self.k.value(), "A")
                b = parse_matrix(self.b_text.toPlainText(), self.k.value(), self.n.value(), "B")
            except ValueError as exc:
                QMessageBox.warning(self, "Dữ liệu ma trận chưa hợp lệ", str(exc))
                return None
            result = multiply(a, b)
            self.python_text.setPlainText(format_matrix(result))
            return a, b, result

        def update_controls(self):
            connected = self.serial_port is not None
            self.port_box.setEnabled(not connected)
            self.refresh_button.setEnabled(not connected)
            self.connect_button.setText("Ngắt kết nối" if connected else "Kết nối")
            self.sync_button.setEnabled(connected and not self.pending and not self.parser.syncing)
            self.send_button.setEnabled(connected and self.ready and not self.pending)
            if not connected:
                self.send_button.setToolTip("Chọn cổng UART rồi bấm Kết nối.")
            elif self.pending:
                self.send_button.setToolTip("Đang chờ phép nhân hiện tại hoàn tất, tối đa 15 giây.")
            elif self.parser.syncing:
                self.send_button.setToolTip("Đang chờ FPGA phản hồi bước đồng bộ, tối đa 5 giây.")
            elif not self.ready:
                self.send_button.setToolTip("Bật riêng DIP3 rồi bấm Đồng bộ FPGA; xem nhật ký RX nếu không phản hồi.")
            else:
                self.send_button.setToolTip("Gửi ma trận và đối chiếu với kết quả Python.")
            for widget in (self.a_text, self.b_text, self.m, self.k, self.n,
                           self.sample2, self.sample8, self.python_button):
                widget.setEnabled(not self.pending)

        def toggle_connection(self):
            if self.serial_port is not None:
                self.disconnect_port("Đã ngắt kết nối; phép tính đang chờ đã hủy.")
                return
            port = self.port_box.currentText().strip()
            if not port:
                QMessageBox.warning(self, "Chọn cổng UART", "Chọn hoặc nhập cổng, ví dụ /dev/ttyUSB0 hoặc COM3.")
                return
            try:
                self.serial_port = serial.Serial(
                    port=port, baudrate=9600, bytesize=serial.EIGHTBITS,
                    parity=serial.PARITY_NONE, stopbits=serial.STOPBITS_ONE,
                    timeout=0, write_timeout=0, xonxoff=False, rtscts=False, dsrdtr=False,
                )
            except (OSError, ValueError, serial.SerialException) as exc:
                QMessageBox.warning(self, "Không kết nối được UART", str(exc))
                return
            self.log.appendPlainText(f"Kết nối {port}: 9600 8N1.")
            self.synchronize_fpga()

        def synchronize_fpga(self):
            if self.serial_port is None or self.pending or self.parser.syncing:
                return
            try:
                self.serial_port.reset_input_buffer()
            except (OSError, serial.SerialException) as exc:
                self.disconnect_port(f"Lỗi UART: {exc}. Kiểm tra adapter rồi kết nối lại.")
                return
            self.parser.synchronize()
            self.ready = False
            # Existing HDL accepts M while idle/input; dimension 0 requests a known error reply.
            self.tx_queue = b"M 0\n"
            self.deadline = time.monotonic() + 5.0
            self.status.setText("Đang đồng bộ FPGA (tối đa 5 giây). Bật riêng DIP3 trên board.")
            self.log.appendPlainText("TX đồng bộ: M 0\\n (chờ ERR rồi READY; hủy dữ liệu nhập dở).")
            self.update_controls()

        def disconnect_port(self, message):
            if self.serial_port is not None:
                try:
                    self.serial_port.close()
                except (OSError, serial.SerialException):
                    pass
            self.serial_port = None
            self.ready = False
            self.pending = False
            self.tx_queue = b""
            self.expected = None
            self.parser.reset()
            self.status.setText(message)
            self.update_controls()

        def send_request(self):
            if self.serial_port is None or not self.ready or self.pending:
                return
            # Consume already-buffered mode/reset messages before starting another request.
            self.poll_serial()
            if self.serial_port is None or not self.ready:
                return
            calculated = self.calculate()
            if calculated is None:
                return
            a, b, self.expected = calculated
            self.fpga_text.clear()
            self.comparison.setText("Đang chờ kết quả FPGA…")
            self.parser.begin(len(a), len(b[0]))
            self.tx_queue = encode_request(a, b)
            self.ready = False
            self.pending = True
            self.deadline = time.monotonic() + 15.0
            self.log.appendPlainText("TX:\n" + self.tx_queue.decode("ascii"))
            self.status.setText("Đang gửi ma trận và chờ FPGA trả đủ kết quả cùng READY…")
            self.update_controls()

        def protocol_error(self, message):
            self.ready = False
            self.pending = False
            self.tx_queue = b""
            self.expected = None
            self.parser.reset()
            if self.serial_port is not None:
                try:
                    self.serial_port.reset_output_buffer()
                except (OSError, serial.SerialException) as exc:
                    self.disconnect_port(f"Lỗi UART: {exc}")
                    return
            self.status.setText(message + " Bật riêng DIP3 rồi bấm Đồng bộ FPGA. Nếu vẫn lỗi, nhấn RESET và thử lại.")
            self.comparison.setText("Phép tính thất bại; chưa có kết quả để đối chiếu.")
            self.log.appendPlainText("LỖI: " + message)
            self.update_controls()

        def accept_result(self, result):
            self.fpga_text.setPlainText(format_matrix(result))
            differences = [(r + 1, c + 1, self.expected[r][c], value)
                           for r, row in enumerate(result) for c, value in enumerate(row)
                           if value != self.expected[r][c]]
            if differences:
                r, c, expected, actual = differences[0]
                self.comparison.setText(
                    f"KHÔNG KHỚP: {len(differences)} ô khác nhau. "
                    f"Ô [{r},{c}]: Python = {expected}, FPGA = {actual}.")
            else:
                self.comparison.setText("KHỚP: toàn bộ phần tử FPGA bằng kết quả Python.")
            self.pending = False
            self.expected = None

        def poll_serial(self):
            if self.serial_port is None:
                return
            try:
                incoming = self.serial_port.read(min(self.serial_port.in_waiting, 4096))
                if incoming:
                    self.log.appendPlainText("RX: " + repr(incoming.decode("ascii", errors="replace")))
                    try:
                        events = self.parser.feed(incoming)
                    except (ValueError, UnicodeError) as exc:
                        self.protocol_error(str(exc))
                        return
                    for kind, value in events:
                        if kind == "error":
                            self.protocol_error(value)
                            return
                        if kind == "result":
                            self.accept_result(value)
                        elif kind == "ready":
                            self.ready = True
                            self.status.setText("FPGA READY — có thể gửi ma trận.")
                    self.update_controls()
                if self.tx_queue:
                    written = self.serial_port.write(self.tx_queue[:16])
                    self.tx_queue = self.tx_queue[written:]
                if self.parser.syncing and time.monotonic() > self.deadline:
                    self.protocol_error(
                        "Không nhận được ERR/READY sau 5 giây. "
                        "Kiểm tra đúng cổng, SOF có mode DIP3, dây TX/RX và GND.")
                elif self.pending and time.monotonic() > self.deadline:
                    self.protocol_error("Hết 15 giây mà chưa nhận đủ kết quả và READY.")
            except (OSError, serial.SerialException) as exc:
                self.disconnect_port(f"Lỗi UART: {exc}. Kiểm tra adapter rồi kết nối lại.")

        def closeEvent(self, event):
            self.timer.stop()
            self.disconnect_port("Đã đóng kết nối.")
            event.accept()

    app = QApplication(sys.argv)
    window = MatrixWindow()
    window.show()
    return app.exec_()


if __name__ == "__main__":
    sys.exit(main())
__MATMUL_FILE_025__
chmod 777 -- matrix_gui.py

cat > requirements-gui.txt <<'__MATMUL_FILE_026__'
PyQt5>=5.15,<6
pyserial>=3.5,<4
__MATMUL_FILE_026__
chmod 777 -- requirements-gui.txt

: > build/timing/compile.log
chmod 664 -- build/timing/compile.log

base64 -d <<'__MATMUL_FILE_028__' | gzip -dc > build/timing/tb_matmul_full.vvp
H4sIAAAAAAAC/+y9bZMkN3Im+D1/RV7fylZ71yLxDsRyb8wokqul7Qw5xuGsVtLJyvBKllhd1aqq
5nBWt//9gMiXigDgCERmUORqi5xhd2VFPnAgAHcHHrj7//l/7D/+8PT4sbm9//jHH9/v/uPtj3c3
P/rHp9uH+/0bTD5C+798etbmzv+HN58cfuv8nf7zzZO/8/Z5fOrbv/v9l599+tv0+x/f3948377z
N+8fvb0dQf5qj8nxN+8e3Ic7v38ztnh3az7+SYkbwf7q7vb+w09/9d39h48j/sdPf3569u8+il94
s+p7P37v7m7ily/85rP/KXbngi8ThPjNO/38/QXf1Zd+MTY6HL/2hxv0EzcWCYVJcBTtP3qyD+/9
/r22P+jv/Nv9m3/34f72+c35T7LHn+z2H6X39GR1bAzt0RQGGSVeYA4CRZRnk4R99+HuJny4u3tT
fkD3isyB/2rY/1V6+78/YUtvFRsi9nv9qN99fLd/89dffnvz1R/e7HH6On27/78/Y/8Jzf/BOP4/
/Renv8V/fpMjuiniZ7/9r0uIM/T4b4HI8Qzx93+9CDfCHMSswPEp3O9v/vrrP371+aff/N0RlS8K
mQYBF6jDHPXLz7/46tsvvz2hsg7UiFugujnq7z7976vELDovcAb45VdrAEsJRTaaX3/1xR/W9Lki
YjaS33z61edf/65fyto7F9k4/uHLv/nqi89X9bzAlDjH/OpvfvvFqr4Xoymz0fz7L775etUMSlL+
9qw8CFE8KY/w4d4+Pzzu40ju8dv9j2cd5R036Aa93Z+/I61QDMVPYlv4N8c/MsxxNGFMK9gcc/wO
bWFyYUgTU8d5VmK6NqatyDlv1GeQjpEqpBxCkNgZI8wE8q//+J+/TZjpwXEmj3/N//hkN+2H1rEf
+4/u/fPH5MP+/3pzk6w4Fm/e7tn+KMy0sU/28e27x9vkBcxwzBnnDKIiCNqjso8giBU5CK1gjC8P
xBiNnH581H/++Gn/RsfvC5oAME+GbPZkmD5pGk96M8r1o378+DY+eft8c+vi4xTnD4bh3IE35sPT
n0vpsY/LCpTeIHpqKQL8+dnfPP504/Rz6obMGjMolM/+qO9G0VD+MDYvD9vvvf3hRlvr72qPEpU/
evC6as9SPnn27ofqI2E6ePbh7unmvjZ4hg3nB5+eE96Hx0d//3xj9ZN/M3+UT5p13j44727SENSG
SdCXd+Ie7v3pnbw8IweO4jPgS4nreiaY/+l9dG9jk4/+/d2fM9HkSy9InFbh9vHpeRzr97Enf7Z3
/jjP5t9SsvKt59s73/jOwCvfGSdA40t6Mhrh/Xf65vmnckAUxkNrQAw6r5zU8ncPd87fn9dP2ehR
OYyv63t/5260c4/x+XyhGateRvr46HH2U5Y/68QE9CF2/fGn2vTzdDr9bu/v/ePND9X558NsPG/v
33+Ir+zh3fs7/9x6D8HNvnenO164Rab8Uvt9Wzy8dPjuQbvkYD/e1jptyYsiPTz6GNVdqY1kQDga
R+g9W0qzFkcJj2+E8Pz1WYZqz48KCRfPuuxZSHVZrqdv8L1+eopLLymFp9prPFj7I/B7//guauvn
6iAJ/zJI77//89Nt3JbM9e1MSYRAG2vCSldHm3RrtsSQaC0xq2adftT37uHdQRPW+jyw2dPe+ohY
NVFWk5eJ9yE9G1XYjX5856tjr/356TiF7k7P+3t3c/9U+8LLUp/Ah9v726fv6y1YMRc9PX977/xP
VekdexnlR//04e55okvmXoKkDh5ej85uz9MZaaJqMqiBwFABv8y3I9Bktc3EdwgV4s/mx7RRFgLY
qJva/sf772pj5bCbjezDn55u3lUfJBPfINqQmuBTO//kH2/j3I57f197lE3G4+lZ393dPHx4jqq0
+uxMxPFpf7Re1cV92B68gD9WUQV/GeXxIUj9HfYW4CCLuUGIXtCNub3Xj3+GlbTLzH/6jtXRi2p8
5cX2H56PE8M/jz5S0bMBz8br8HCcRfXBGkr5D8MBy6InWiw9/wypQ6+ZbegvZ3wBVH8Jx40TCHR0
CaZAgEo9bspAJEdekCLK1D+f6mXrGyB+sqiSfvuTHsc0TdvT+/riZXpxrtPhgf8xurH7e/+dd+nI
7QyHJA9J+2XfwbjxnbNvtst3RPuPHr37YP3H93ErWHZovhUdz7BO+8bf/fG///1ezYbysBGp2L/5
bp0edsFxX5nvdYchbwBnDYQM7WgRexuIE2z/kX33/mP/z3s+nwbIn/fms73r9BjTIY3KY8zott28
f3wI0W15s39zr5/jBHj5gO7jq4kLbS/SnMnPROunm/v4z0fvH+Kiu70PD3GGfPzlV7//Y9ymH/ZL
xQN48kD0qYvfk8nvD4v54GqWT9LJk+O+p3iCnZ6gI9Zz5RE+Abl9evpQeURMUMZHjua7eFCeHiRp
X/nhvtJ7dW5OxG3FY9zJHCWfrJmg1Gz3Yfx3t/fR07Q/QDsQJAWfaJFD26NLOt8FDvDKPy3VE8Rp
qzuf0xTWP0jYyenG4kY0ajj99BYAevFwxwFIWNP+T3suKJ14TP6+JvV4NABJTRyZjXby/JpjPRBt
X1p8eYeHc5W54sccOgpBOtiZT3tbWrj4jJio9MP0rJgXagTYiqA5wtn5JMX0wPA4ae5e9sRR3Adr
P7zX9zZZmFFb5LIPVqO5p/zh/v529ORQ/iT1uT9zXPM1W8qhszE0UOTnDsGIBcwcG43KrNnxdCUf
FMNkPigzW2bo2Za9f3gC7d9UMXM8nBWz/vD88KyffniblpzXj2/Of9I9IW/H/2a6eFTsdV3843Tb
OzvSs8Xsis+g+bHfi5P97ec3c3rro4nd+GgUcH9QbX/x/sPT97cf/xi3u3tGBjYISYZordKEOBqH
v7AP9zYamvZDT9GM+sMjxQsdnxTsX6NFcTpLB1o8/AY3hT5M/NmDBUJLivPbOz/57Q36CJ1GPJ0l
AF84df/d+9u465Pzlv4puhLop/+xT2DRVeGLot3+9PF3/vnHiMTegm29yK/3mbZ4m76HuqWO29zb
5EOtHp1T78aeocNo4f12I09WjzyDR572jHxdtMNynYnGmqIdvjAXDQtYNl6V7apFtjxk7+MDT3sq
Zz+y08KJCuj2JPP5w+MzpLvv2RfiTHuZ4umL6ZfN+Tz6ZLP5/DpAswEa3ajlBT9rtH/BZzN/tuDZ
YSXw/b+yojmuQHpqN/qN2f4rWpKamT+c/bz8he45fzv+9wJD70Mgak7e3Gnj797MnvFazfyi+7M7
tGDpRxEbI3uCnuuYzHyeVEwcNvyReNEx6cJP7NXdx39KvZf7N/8u6GedGDtK/v2TWbq6Ecfyd9Gh
jS7lPg5Q/OM/xtf45u2+HJt/QcmN/J/phUUB+rszri2S9aZjFH58/vgxms2ZphgPl7GQUhIsRtuI
JP5kn9D+Hx7NVvzn8Li7/fHjPz1Wh0jFIXK3T+/vdPK638Tf/xVlT/u/QG5/fFP/3/jD/eEvH9Gw
/1Adkbel7HHm/Sf0NvXr7ZNgv3m7/9v44+Nv9v+C0zbyfwKT3CZebzrJxwOR24f7jyIS+eiDiArh
TXKKb+4/vDM+ubezn+geD2/H//bP/U/2/00/3qZLefsJ1v72aW8eHu72j/75w+P9/kd998HvH8L+
IFsu88LEnwJPXkXqXXLJUXwRSbA3cVq8zK6JcoEdyHw6xdd9mjb66fmkZGInpo5BfHq//zTO9e/u
988Ps27/5ai5btLDN88PN3ex3/8BeFdi3OkWCunRp+OJNy9/oXuBx0MgfJFCstwv7DxssCTUdx4v
FoUPEyJnptjar+7QC3iRn3cVizoLR4VFP0rv8qSxwp3+7ubdw4/pLJE3WjjuItbIcFYXYxsPj+nI
TyWNlSQoFSn9SAGKNM7I9Yr0y/sTDbw/HwZOtGZsbV9ti+ca6bOvf/f7r7/64qtv97//5uv//OVv
v8iU8st7zZbN3d2D3efmc7Z8xjnw6WefffHbmz98++k33958+/XN57GtNzMTnp4q9N2Gr+rpg6ms
15r78KJZpxMrPDz+sO+xum+h0finh9v7E9ij99BjvSMax/LbL27+8xfffvZfUP9QRr8wjVVy+PCL
zzfO3aeou27fvav6grU94swFPY/Tv73RxReNLnkd3aXR/ezT33/7x2++uGx86ev4Lo3vl3/4wx+/
uGhw2evgLg3u5998+uVXFw0ufx3cpcH922++TPrhouEV/zsO77ojyZOvPzmSjN4qbm6wD9/oPC6N
aOTS89LTJmMuHG0Id/pG74FphGOtfUDe25/lIC8TesVBXnX2ng46ezdHcu3m6H/FQTkdbjYHpbJv
k7V9G+bAxk2yK07ARsr/40RGZxs3fD4YbarOjkGcHHjPV0Q6sXraAOfdgzvjnE5b0tzYy7TNfIpK
MCq/kPaZf/PNl5//w18g9zb+/x/3n/2XP371X2/iX9+kQyx8PMSi5DfTM63xx/KU4l/IdBd6yRby
38CE/jepuv6X2agvj0wvYVGYvAlhkWzfUSOwfgPd23LhCcxbxseWSfUUScr8FOmrh2f/H/dJm+1v
75/944/67mn/8KN/vNPvP9m7h/39w/P+6cO7/fP3/t1Hb7KzpOLgUyJfO/jUj++OAS6zv9M9ZWlj
mP7ovwb3Mg+dQHZ+cJmCq+vnlqdWZ29kqn/OcKCGOsfvXOIlne+nz59cdeHhdCceuvCAexDGM8HZ
g8VbxIHX3uLhdtwYODD/ge4JlW8Pf1z2HsPQewD90m7zTYZh6U2yyROzRULoMF8l/y/C5P9Z+U++
UuYtMDRv4bNP/1Ae355GpQmE50DXiplPBeMYqrNOcTjTlPhwe+fOS3v2U1zVSr09/NE/KSaU0wQt
UU6xweR+LZJOo8jTy2dW6jZLEp9xQs4CHGrPWKw6lc1U8pqXRQeSuVmfjWziwbEq4i6yi6GhnBSn
+w+jWHG68jRl4b34uTMXKbLTaE22e+IjrFo80PEb8BOnrlZYmpddYGxluHCPep4GM6EJagp9+EZL
6MPLWBCa4GyX1noVy6N3dBDF/Mdh6iCqQy+HubuHuvuafWGtf3iI6nzxD7O5n28xTtuJCSeeuPBi
eqdx657SW7zQ6NcWLll6yfe+3G3G10wyN78l3mzB7rtW6qGN/gnb6VCWK2PiUKYlcmwZ7y/q23pl
tLwC+nuWKapZz7A6aq7hsp5988Wnn//dm54+pysG6Rfok8nNgomNqJtejZTuMb3//ME/Pb8pfo4r
TY4+WfzjKvM74q0xwKPgk0AnbpFbuKbgNXekbYDjM2oSpd5ngA+yV9WQQpka+t3JBPeZYU8vssyk
dUJ+7OFlJ8THIZwYOPkRaW5Aj9+40irHVvilVvk0N+ZCN+6Nnb/RVOLju1kSWjascv4qlkfv57DK
WV+vtsopnwlklRVZsMpYLFrlLV4XZHN95eh7duvx8FLVeCRc7IsPE0x9sneP+k83B0U2XuSan7JH
gOF4ppyw9p/sv7h3Scc9P0Zd5396//hRgU3JMjaaYr+gBn33NIONajcZgcPDk278OA7y/jMdldlf
f/31bz/+7dd/8+VnyYocmuv2kpbndf7Gem1tsZIntjYt6WOvZL8+6j4QyxXfvGV2bJnvt1OrFF2p
Vrs0FMWbqlVKrlWry5ud2Ar931CtBlitsl9OrfZsZfrUKmVXqlXKz2qVso3V6hG7T61S/m9JrZ6X
Nv3XVqsUHVuGt4X5oDR3QaOjDu2DrCij692HtOc5+PzqJ3Xz/PB+vOOOhpRtjv/rBNWnBCfNqPpJ
MqJaTP3Xf/x2+uAhqQUcWo/nuZrgAHuSpUyC4+wJF0U6JjjY/pQnoBps/9KZaZ6U4slh+uSYN6Mc
YjR9pp5vAOPpM7P8N+Wz01cyS6tTPvryVsQ8K1D5KDs/Svk8788082VA3M+yaX762Wc3f/smTjSW
Lj61817iMpNmwptl0vzit1/8rhtwRJwl0oyAVMtWMknsPZF54kHK4PyUx1RgMOSxzSyAX7cg0+UA
vCDlGOwz/0Q3Ia3zLSkPbWaQSjQgD0mAmpCpzXnHiZBtSDKF/PqbefYT6YQt0ocSqVCeqTPPG9ke
S4Pz7EaknTlVatXKcloVUw6+nY0VuU0yvE6TDGhfJBetZtaMUx5I3CONsQVGHSTOPxBkkozoBFJm
KD3OQRDE8QKEVyVRAgbxuACRNUnS1IVBXA5C6mNiGt2Z5Dw9gdBqqi0CptqSFhVjQmQtvUWafSAI
xh3pYw96EMYohoTiqiDGwSDHhGpTEHpKODMDsRYGocW4Ul6VxMHTxDJZgMiqJNE+gSC8eDkMHc96
s+QjOBvZaQomFQZVzVXcTB+9mMI4zixaiJdGm8g8gXGSoCGeR2vFw70iSlzJsszYbBCngoCvQoai
r7L+KgiFUVQxyXktN2iy9yDGUEzPoa5OG6te8+50yXBCpIhjcHdqpjaO2SJDUwSyk3SJ/s6/8/cp
WU+WbU9aR7M0rdOMrvMc5q2EvBEorMz32pTemwytSPs6l43SlmzTnNhlUtg5EmvkYZYOyQwJSgR4
SC4L4uBJWtvDiN+YD6HMtyjdxBqcssHV5+nBfQNbJLLAabymo2MNok1Teh3RWmkuj+4qCDdN2Ple
/zkJVkvve/QGz5l1710tXVV8TIq1OVpbs9EpekGq1ibiUGZhnY1ckd0VHLrBrc7n2pTsJRv/JBPr
3H0mpiWQYVmqsBoEb0P4tdlTm12yk2zy48o/LLWRJ86ddyCF5anTu9yLA54/ztTseYHW4Qu9Dl8J
EP+oj3a5T90vz8HzXfW8OdYYed4Xr2OMSsbZ89EXLZ8/WLIxzpZkzzvRwEcl/ukEpIqPSnyfyjMc
DnL3/5DqEqX//2PptpbecOlkV3z3Xe64Thpje6LSbP/HtzVZC5dylzteKRHg7fP3H7+LCmE8Fc/b
qnh8cxAajoP18Y/7QleXnl4cbTE/gOUjQnYAezAWszNYzN3T+xt89/DdrX0TO05TBpp0pDY/jB0P
dP/3OYw9HbDWTxHFNEvp+NzrGezmZ7AuzbjqGWycnvyCQ9gEyKaAn3/67adnRNZ9CjtHVFPE3376
h2+P8eBxyPieHYvxVCSx0+/94dsvfv+Hm99/8c3Nfz1+EXXXgPL3H96dLTL1NhUESp+x/V/SMdXN
my8/T2Wg6L9PAXNvx0+O6SwOn+HJZ/jwGT4+d04dcPj0+OSxg/EjfAI8hGkfPjo+dQouHj/EaLef
a7jk4LaKIREsUe4TD+3TTDxamBakya0FdqIJSbBagCwMEA4LkJS2IVOb2SdkaEMKuQBJaQ7JWBtS
mTZkOjpewQUkSLvwxlOb2Se6/caJ4z2Qxd6vhUkJK07uZ5A+l5Ji3ji4T4O/JKXHOSRpj2VKadyE
pCpfPQfyBoZkZGESUR9yyNCmAlitiNrsAZlPIqYWpFyooTa2mX1iaRuSLqxx5kVtU9jC5GRh+aRG
559wbNuQjDfnZRqZDJGY5rzkfGESMZbTXkmI5liG0IYUIZ/qcmGqpyOC2bns3yfGdLKkNRGntzE7
My7/nm+oSA6crqXMunti+dDyP7/Z/sF5rT9lMHh+vnQGLa1Thtcq/SF8yuqdt1U9IEhAtuSvkKqe
Omng7DehuJLAwqyK4nGDVJgpwtmg4J5BcaY2KCMfVxkUAXfHD2V3ZL07ptUdDbxj3PGOPR18tTtD
vTsaesee6pItJVUeLBk/EMWUdCmpvuNk7xqDEtA1g2JZbVBGfrEyKAHuzqSAzBllqHaHgTOFU11O
fFofFIUag2Kpgip/Lg9KlMLVBoXWJ35sC+yOMWV3qhO/YJPmTShoHff0xspab9iMdJ02Bfamws2z
KuuavCHoCFXQCkpVQ9Kc65sLaoFXjHEH6ShoqA0Kryv82BbYHVbqNi6qR9ys1R2HoVq1Xd3htNqd
+jJ28IUFwV3ZneoyZjmlM2+CQ2+npzeiOmMFrs7Y2BTYG1mqE1GtmptcaxilXMWi/ooNgVFUOe9F
dd4nnxxGCeXVFlRHca33o4Hp1lMYWYqh6hnI+upx8J0hocvVI+svyMMXOYQph1bWXxBtTloPqpRO
rWJxdVzklN6bNgf2yFZec3UZpp0RiOLKiatIFYUYGMXLEqVqk9MGCB5dT6+acqGq4VRdw3l4BUlS
OiqqPrSy5Vt72biw0zNZJKn6owOuTpbYHNgjWvqjA60xyiw0X5Bt3fHp6RGr1ksfeL1H8MSVvPCN
CUK1q1ncwRM32pEShVRRPKyiYq9KlKpyEQS+9SYVKVGq2j9ZYBBlQs6f7yRWeySGFoovUVgVpXHH
SZa7IILrPQqtdRSQukItyJdd1GTKEWBTF9sCu2PLyVLf1EkC3z6R5S6IjHup8i4Gb9w6kb58z+Nm
qrwjEqdEY2z5pfuGUYhymlBSdcECfD9ShmKayKrxSJQG3BOtLj7eiUIoVJslsr6fi01BnVG4mCSy
up1LbAwIUhqgulFOjExjRBy6ZkSqxkfR+ojAukSVtkdVt4S4cRFXsULdq6omwY2LuIoXenqoOsaJ
gwJBRLHwhuq7STwUDFKMyVA/vCMDDCKLMRmqVifRVyCIKsekfhjJYJ2mhnPxxv0bna74HQoef5I/
9HIRLf82Kutb4kB5eplgkzcYQsNVtHG7A6MRCI3U0Njo+sFoFEKjNTSOdRONQWisijZuD2E0DqHx
GpoQtokmIDRRQ5O4/U4lhCaraMaAaJq/TEoDTcqXK9RZk+nb9Uk5ngOATdYnZUKrTkqGQxONQGj1
STmezcFoFEKrT8rGFE9oDEKrTkrRmOIJjUNo9UnZmOIJTUBo9UkphiaahNCqk1IReMFMb3MvXIVu
XQsdJgE/11zZP1zHP14vfbmy/8n8mcmt2nD7+PR88/Ts31cPTxoRZINgK+saNwUX/mV1j2iHi1BH
vE/yZ6uLfARBpeuNw8DART6iYQgN19A0rKVGNAKhkRqalW00CqHRGprzuonGIDRWQwuSN9E4hMYr
GyCEiWiiCQhN1NCIxk00CaHJGhrjbdkUhKZqaAK30QYIbaigxV/Z9uwFFwNGNbyB0TYevBxwDU/b
hdUFLghManiW+DYeuCQwreG5cW/WwAMXBWY1vJTjvYkHLgtcWxcEOXiVKdlf0r2pYIdJWEtR2X2u
Xwf/8ugPY3zSKUJh+pSehkXplhWhMDc4OJEFMYGxMQ2GcfDTvcjkDnLNGqmWOF53hqAdr86BQIF1
haC9xDY1X17wrVCv/CIiJJRGk+CTBOPjcJe17uODmBQPmvqDdpry8L7MOXy6kHQEe/jwfJ53uV3X
dBKIFB98H58da1SMoYLZCaOHeTdNJy/x/fcpvXdtzVjYt9Fs8vbeP/rgn+334MzkmjaQfAXJ+TGY
qTx9bZwQ6gkn+YIEjg+GDxp03H+dfa1/1pVIzPTEqa38i+gUXvtyT0AwP2bngZs7OlgFGC7AgkSE
LoCROhjJwRQa+KEcRwOM1sFoBUwcctMCYOMN7tOomtqoalYd1fTFclTjtuMQVgU3VxvVBFYZ1SEE
twBG6mCVUU3xWwtgtA5WGVU0INEAM9MQQP3u5tHd+PvqeqbwSaG2bBqYGPXnD9NjzzOEsA0Iv2UY
p3Zq4zBO7Ukh4ElNVLlODh+Kam/Xh4Q2hQtq08hQg1h3ZGgThwQgQDTP4QLm+6CmLz70Jey4KRCT
L8Yywj37ioNmxpvKo6pJk2cMI33xdYr9shGoeNy0Hp+8/D89jshlVyx8fGwmB9kJwFQBHLxczeQQ
OwGE28eqCU/hDAVdcg4oDecAztyNHEtNknn8aaAafjxp5+xxNsCP0yzaMz4uDfw4LoUxrImeC2N8
U/ZcGK9XjExAxK0YmYCoXTEyAYlhxcgEpN2KkQnIyBUjE5D3a0YGk7BmZDDDa0YGS7lmZLDza0YG
e7VmZJISXDEyRLBVIxPkmpEhmq8ZmfiW1owMCXrNyAyyFvh92G6Xgdw4aC9XPW/1uuc9XidP0HjF
8wRhTlY9T6xb9TxT6/AFW/V8Svez6vlBhFXP60BXPW+5XvW8M3bV84GzNc8TjDrmwx+y0/2b0V4f
Egao/T9Ekzz++4+zjR1FflZvIK4ojFn+ER/M/KMglDmkmq41y5aa9Y6GeZkDJIyiWRsKMZE9FZQO
YLOq3WzcLCJuszYMEyr7iOGRRZ8NE9Zwb9NJartdinjeN8x0Nspxzev8KTS4UGTNSM1OW2SHf1Pa
idoUqH/M6h+r+sc4n48SrUr0gcfLC2Ni6H9O2r1wriuXf3b5JZxVDY6ZP1Y0mGfbSNdTzg3qe7cv
juyyMF8ywM9jUj7PstQwxXnhLqcrD/259z39SbFxuzzODUwVg2kpn1+X+iWFjK0Z8HQ4vsuDtFYB
6KyHKaBpFUDIJRgTHpwTrKRcLof8Knkr82Rrgy8GI0VFrRm8Q6LcftFTrNMuPzeF7QMpEt3QQ+Ka
Q4Ok0p9KONIuDwoCp+94irvL2Qaggychi0ifXR61s2ZE2Xm99I1oisXZ5ZEoa0Yohb/s8vCRmUIo
yPddHlixSmCdAaQIhLOGqEcfF2EPu/ye/RoJ0uX+XX6t/ZRVKFV27RAiXaff5cf2L/cpf/fH/z5G
UucX1svr9GXIwHjdMo8md9Udf2q03DAd7qODj+Pi8XS8P8sGVdMfCbNyd36X32AH26XFYk5X1cHH
yyRXYszEMVFzuCJmwqxcq9/ll9tLpXN6z+Vwiuqm6fR8ZTw9WR5PUeT7Hu/c7/Kb76vSko3pNfpX
QrrPvssvlZ8O91JSoZxyrlwe3+WfzFN91XruSe0C+CzDlh/jGQ8Ztr7z9/5RP6ccW9/dGH3/w9M/
oH98M/+B7zE6JNdCIs+ulbJ11bNrvWQN8tGo0mnWoAR9SBc0Ah/yBWVJwwPxC7lHLMsSrgbcSMCe
fq8X8mWkk84McmBgfm8Zogg6v8NbiYQ5nHDWI3dDdBF1LUc4yTECEiAGHcqQNFYTJEgDgzhUTe9d
SqIad98lBmJ/l8OhA3Fl6uh52Mq0FVgEgi++fp+EEPXYr9r1ewmlS5chOo6mL0l5mmRwZ5C+eDyp
REXEMKsOJ9KN4UThiuFkiNcC9qvhHaklYDQZKqe4rA4m1jDTkNZQlpoxV6GHxVoZnl3eytQY5I1U
+rXLl9CiIGmxVqb9Lp87oCCK16brrOI21b7MtvjhRr85sE/uxiQq96Cwk7qWb/diP+RWwI+e8tY5
Fv/0mAhkOMsiPZBe1Vx9dI5zp2spBdk0HWJ8qp4MkU9zCbqqSGIi0iOUfFG+ZA8k42N55kCFBTvx
Q8fMgZ9//s0h0Z8YL/QtZtbLUgcmREumiH/9d99+cUjYlyq5fPHVt8kOi30qJ9wBjgpwUQf/26+/
+fyITLsTAs6RdT3joRhvSq6oO/OyCDEYzNgRlcWwryU+INMrPdOmGuoUTvzTEZrMBKqlQ2J1OcCL
A3xwfnofzPz5+eWaYX4xjGuEtrj0zjUTLzdv3vl3h7iQoviu5Y5P2P7H81VD6B4I2Ob5xtORp388
3zbMm1Ra+1mTzbsrjQZ1ol1mrHxV9gOPDaRz0ZjSOTGfXs8oES18Sw9mhXH65fJFuk9wUnGNu5bw
20NKi2EmVG2EDo57fdIhhZycIYxquYbBoDtxSErGZxh/enh0lUIScWCcb9w5GDnYl/2uSP8rt1Np
VCrjtMtfQHY6wcp1WGqIssun04mZgfa6ZqANYKDTtepXA/2zGeg498S2Bjoi6p/NQEdw//MYaMYx
2dpAY3qFgUZMMtdtoDFtGGisLjfQMnimWLeBhiKVE8wgOg20DFpNyydcaqDT3VNCegx0UCb4bQz0
6fLskoEOMp1ub2CggwhM9Rlow6C3I7gRvQY6QFfFZeCWbGagIxoZSI+B1uCkizYI9Rlo48FzjyB8
n4EOXDW26hM++0oDHWZZpqsG+py5eqohyi5XDLTXI30Anqbi6Wkq3uA0NVDh5NJpanb0GRC2K09T
A0KqdZoa0GBXnqYGpFTjNNVwSrpOUwOYEQhF3ev7TlMDgzEU7TpNHW9EAiAce9t1mhpQK0uMZOjC
078oQroh1HeaylDDHDJ+caLaKISRK05TGQfHM/7RdZo6TrLG0bC/eDwFx6jvNJX4xnBSesVwCv6y
uVw8TQWTjyDhnew5TR2VAKyiA+s4xDxTm7Ph2eWtgIeYgdX6tcuX0JIg42KtTPtdPncAQcZGKtN1
agsGM955vvI0dbQor5u1DTZrxPCNN2vEDD/fZo2cCl9tvlkjFm+9WSP88s1adFWpEt2bNcJbXJ++
ZrPGqRHdmzWiQT9+UplxcbPGHedbbNaEmObZaWzWxDRL6HWbtWPI5/JmDTG6yWZNIsl7Nmtj7Avw
duRgePdmzRkYxvHtNmtSI7m8WRsdd0AeRVnXaeoY5wNiCNm5WXO44QmMN0q22aw5s7RZI7qiIcou
VzZrimF0/Wnqq4HexECn2Te4LQ10QtT4ZzLQIzj/OQz0iDxsbaCpvMZAK+t8t4GmsrXfsdcYaDWp
wrxooBt6zh3Dh3sM9CCE2eQ0VYy1yJYN9CCM28hAH7MHLBpojbDbxEBrxEKfgdaggdaDDp0GOiDO
YRi/oYE2dHJ80jDQAzjpDGW4z0AbCWPIPgMdEINDrMdfbmOgxxewYKCprWiIsss1A63GjCfgaSqZ
nqaSLU5T9TDYxdPU7HJqwISuPU7FyLaPU61Ye5yKTQCPUxVyGqme49QxlBqYfYgHXDtOLVdlADkF
RLXvO05NYdTAdRWiDa4epxaSYN2oUiUFUxcn3SbTmwfT89Qi53ZqpiHDABrEjlNIwzGBDlRLiwgf
UBsnbd+BKs4rS81a4OTiEUXaKlw7US0HNLbSEEFeNaBeM+BItRxPDs1QpLXnXUeqSRHAejqopeiG
w4KtjM8ub+V8ksnKxVrp1y5fRouCpAVbmfm7fPZAgqRGKhN2ZhCcENcfqY5m5XXHdvWRKpKKsk2P
VBOi+rmOVNGYAv/nOFKNyAxtvWNjwzX3XxS2/UeqsakG4eevuKCKFKkWdKjv2Bh8V9Bw1XtBNT48
CaK5/IIqGpjruaCaHgxikx3bOfHdwo4tPueF2mDHloCmmdoaO7aUNAeydmnj17tjc7DRVFhvd0FV
n3JctndsyXkHjThXXTu2lCAIwrCMdO7YalXgpr/casfmFu+/MF/REGWXazs2p8n1R6qvBnojA22w
stsaaHNI0/HzGOgIzn4eAx2R1dYGmptrDLTBL1W5Fg10bKqxg0TXGGiDPek20AKBG8iI022gjaF+
CwNtjERdBtoygzYy0MccqosG2nJENjHQ1jPSZ6Ad6D5ZL0ivgcZgVbsIM6jtDLSTjvUcqVoobCki
BNZnoKGomIihiO4z0Jgj2ECnX25koDF3SwY6rsNSQ5RdrhjogeDmBVU6PVKl1x+pJi8q4MUj1fz8
k8zGoOtIlYxZd+AjVeKHtUeqxIbGDVXFPO46UiUEPA6VhoWuI1VCCYiBjes7Uk35F6Er7IqYviNV
YlpHqkpdegAoA/fD0HmkqlTDICp31SUgjmT/kaoCaSxmJO87Uk3TDO6NFJePKMOe9h2pxlYaIphr
BpQqjruPVBsZKVLikJ4j1aQIQD2d1tHiSWZasJXx2eWtQCeZqZFKv3b5MloWRPPazN/lswcUxJja
hJ0ZBDEeMl95pDqaldcd2/U7NoeJ23bH5jDFP9uOLYLzn2fHFpE3vwQj3DU7NomI6t6xxaYa+pRc
s2MTYui/pSoJGEPhjuHgPTs2OZhNjlTlYFnfkaqQW+3YjuU/Fnds00tOV+3YlPVdIYVjtm3owJsy
27tjIwjc+Gn0sgu9fsdmrFEdOzYC7yANJaJvxxbgY+JhYH07NoJwwxNAW91SHV/Awo5NkoqGKLtc
27HJkWS78kj11UBvZaAPFS+3NNCDJD+fgT6nud/cQA9y86Q8cVN9RVIeMtnDLhro2FRjB8muMdDY
6/5bqgo0AVhL0m2gscByCwONxZgub9lAIyfwRgb6WElq0UAjNi1deIWBRsz0hZGkChTA24kgrttA
K3BXa5gx291S1YYMPQbaD5A8g0K8y0CnahvQ9WovaaeBlr5hoKXfzECrxTASxSoaouxyjfOkjgFH
qh9e8qd+OGdPTZ7A+MdFN1Sl4bMNYgQ+KoXDmSpB9RSqgfIscvvv43hmJdXx8Qg1V9a/WfNp1qyS
i80KvEmzk2IUg68G/leqyGMoj6oP3BRh0RjVUQQGUTAvQ/9JTdlQ0TpYHcA8cYsncN47VL8vW54D
DuBweKVFDkKr/SCo1Q+sLu8HY8Uhtah3o5Jyb/rKoczLqUJbpTe7/JPlGgBW1mTa5bMGFORM8cym
xy7/5CJBxPwIUBhHYQWGXxQY3kKBMZzxQZACywkcat2iJhno5gosyrvYrBcbKzAXAupUYAOFV5sR
QV1+GRoTXQ23wlWPOrXVWPZQ1uCOFFoUy6r2KlNtDGDGYE9Mob2wqDlrVAf4FiItJZFVEAveKlNY
l7wQqb9bD1LfUuGC2SGiqo5DSx1revmFfeHLC/tkqOpj3ciwljJvXHFjXzAfKpOU0uokla3k2lqh
i9PrGF6QsFRUJylY6BtxXCYJp9X5xRCGExaRUhJVBcEwHSwmpTxraWVe1I9rGXt9BRtsQ5EAqk4G
D7ph7Ae6xtjbPJnMISb5Ahurc2OvwxSIVrPSpNYqKm2XyzgtocJKNVxRaLtcr/Q7HuM02eUq5ZJB
0TQbFDY/gwUGJaDaEtrlMrYGRbLaApo6QRIZBDtB5MUJIls4QVFZkD4nqHBHJF5yRxjV23tBVi02
q/S2XlDgVHR6QYzqhhckFewF9dyiGKyH3CBWWpjW1RSD0eWXOVIai75dnGnUodC66gexYkg5Ba9i
OKyqflAJAme7JFTqTj8ozSyIUNIG9flBrFlXw/DL/SDj0dDpBxne8oPge0tdYgTNIUeoMk1bdtto
dPloMCmrnlBlNODXKkr3ltZnmIZBMPZVT6gEMTCDahTq8oQYa7qW9vL5ZRnr9IS0hT0hNhZK7/WE
xoW7y/t3kdG3udHndG70azefUmsVpbbLZZwafV5q4opK2+WaZYUnlKbJLlcqlwyK4fmgaN0xKAOr
LaFdLmNzUFxtAc09IW9hT4i+eEJ0A0/IRz+f93lC+XkQx3rRJfHbnwfxZQeMU7qpJxRVgBxMpyfk
W+dBCjx9xT17bSu17PeEVKvuiaWXmxg7UNnpCcHnMHZguNMTguq1RRBFRZ8nlNLFQiDOsU5PiMNZ
XB2xQ58nxGnL9lt5uaVyUohOT8g2skQZ1SiK0yMGtqrfE1KiNRr28mnqkfWdnpAF0wb5wXV6Qhx2
2OP+mPR5Qhx22L20vM8T8k3f0l+RdEWV86vuCRnf8IT8mjOhceHu8v5dZPTzTMdJsSwbfe9qSm2X
y9gy+gqrikrb5Zql3xPihXuYlMolg2JlNii8xz1MrVWW0C6XsTkooraAZp4QFxz2hNiLJ8Su94TS
5J5f1WqcCRU+SW5NKz6Jspu7QmLZA+PObusKYSKl6HOFUpcbNkY3DoV60hVJZSFfiJdGplVS0/GL
S2pGOXDlrkM9BbwDE+prHOrHQuWg6gYIp1VnqAQxYCYqTXzodYYc6JcNruwP4Az5lvl3w+XO0KDK
mx+AM+SGljMU0FUTdZAWQ95QZaK2YtGcv2KiDgNAkVUmKngcMzChqu5QOTtgr115q6vuUAEiYK9d
eRK63CE+NGcYunyGqVDyhXV3yCHYHeJjjohud8gMuZ0dxEWW3+X1Frjmc8tPa5Z/EDW1tstlnFp+
USrjilLb5bql3x0ShY/I/YWDMuSDkvuI1UHxoraEdrmMzUEJtQU0c4c0I7A7xF/cIb6BOxQn95j7
u8cdyk+GhLBLfomgfHt3aNkLE4pvfDKktOt0hwRtFGo3A4XdoZ49t+JU9btDQ6vinpdXWBnFBtfp
DnkwxEgxPfS5Q6KRs0xU6tdXTZUQBL4txHrPhtLcgm4LmfLuZt0dEk37783lxkoaZDrdId9Id2MG
uB5j10SVtnqGCbhDQ6t8VEBXTFQpDel0h+AoBEkw63OHBOy3SyyHTncI9tslxX2nQ4I2Zxi55j4a
QX3ukCewOyQoX+EOjUt3l/fvEsvv86Stgvllyy/O0Q8ztbbLZWxZ/iErbnhQartct6xwhwofUagL
B8Xkg9LjIwoVaktol8vYHBRVW0Bzd2gMUAHcIfHiDokt3CHhKerkyXK/ROLFyA/h/ObuUJHaumxW
Er+xOySUIp3uUK0g+Mvrtw2irEcXSS9XuEO24Q6F4QorI4ZK+cq6OxRA3R5BQqc7BIdtC6Z8nzuU
ruJBN2R9eS8ecIckXHmee8773CFJm/bfXW6seAi9l6dDI5eE0RhdNVG5DrbfHdIYHg6FyBUTlXPu
+9yh1A70Ypmlfe6QZPAcEzz0uUOSB/gqt9B97pBvzrDLKxQgZqztc4cCa7hDzq9wh8alu8v7d4nl
D3nq+KRali2/VzW1tstlbFp+qypKbZfrln53aJwmu1ytXDQoLhsUOa/kUh+U1FplCe1yGVuDonFt
Ac3cIT++IMAdki/ukNzCHWLG2U53KD8dksYs+iVjNPC27pAii4dSKSHmtu4QMxT3uUNFIoL56+ew
O9Sz6WbWun53SDduySpkrrAyjBDZ5w4p2AlhhNI+d0gOYCYchpXtdIcMHOtDiep1hxycaMKrXneo
5TMrFC43VtjzzjvUqZnGRG0UgO2ZqFi/pIPtcIcaUQcKsysmKh5CrzuE4RfLbehzhxScQgpzTfvc
oWizQBAs++LJpGrOMHHFDMNMdblDqRXQHTqkhul2h4o7y6l/F1j+UaZdrlqWLb/yNbW2y2VsWv68
muqo1Ha5bul3h8ZpssvVykWDErJBUajjyEw6X1tCu1zG5qDo2gKaBdVLruvu0HePt+7m8eFPp9Qg
s5+T68IPjhG/yDHCmM8y3Z/QT34Rn6QHmYBH7Ja49uFuJu7p54R4yA5N8uzQ4wAsZwMY5n7cCf0k
rgCymQx6oeYeLxbjoFrZnOOur4xpqqbrHRQYZc6nCcknak6WGKhlOcB4ta7AWRJCTdHR0nI0QtUU
BqORZt5nK2BtkiJqYkuH6YBMmwOVbhqtybJm6dpqoR8EHmr92+Wv7pwrV5WvpCLTbJEwWi0/liZt
XBvv/fg38hO5we+0vXl3+5N34xqhLHUZ42yJjItu+6R8j0/PjZR88YGnZ//+5kd9F6VuZuULtxHq
Jj3dSsy3f3OnwcfOmfnI/o3zNcHENMOfRtWkfJMHcPmAmj5gKgjD7IEKAp6O76PX7uHDMzRAGE+6
dHq23jVMXvIJ8snD1RyGmJ4fTi/5+w/3P9y4hzEn4kS9I4dnaXE//eyzQ9K9OL0W0/jhSvbBCOjq
afwiIulO4zdDJLMEL7//5uvPEyKOiET1yFhBnMUI/fEPX9z89uu/+fKzm9/98bffHmVlZw00s8t2
enr+9Te5maCmMBP6FLzzmzqiQy3LEx8w+U2aJESrNIEKYQEy8EkqPxkEGpJmbWEOrMi7RfkUQ9OR
GaieIVT++c32D86KXg+8eo2lsL4KzhA/6DJjRN2EpxcCg9RpihIkgOkzBh5cX+7/AbpgmM4tef0m
LClBQI9EBcsm+QWnu3taBH8MFKxmMGBRDYMtR2UAh1ZZUdwAGaoYBu6PfYkuTvkSNZCQjS9VKldi
ciL1NBqWKtChKlsTiM5SLOubJ3/n7bN3VUClwFmj5CTPQEKy9ube//Rcf1dwtI+STuc4/3wGKTQA
hELcJJdkwnhJ8lkkclRQpiIZt1vUFDj1vJRJtUIoVqM5CpjdMmlTCMW/pFBII2OA2aPkwkuXnokZ
EBCMiZcydko6yRWbgBZmj4ZLyVDkX7KoTvyHcYg+mT2JN0jmHnHYJJfEwburTI2UgBjKMhRe8rCm
zse57u+ddzfvH6NzbYGJT8AC5UJPk+BOvNdKllhGlt6x0GSSxvTFx62BLWZmFcOxwHZK5hu7Oukh
nr8dYfCsyNbxybgpfmeqSVSVCHAap2MXxjlxQnp5U5/Mnw3ls+MgllNIoOOR8ezhNEa1ZwdcPnvw
rouHefAz3TXzmavTgS2+R6ym1VmnHnsxXeM2UizhcTvgEm/Sn9KfhI4L7OSu6pvzQM8WohtzWi9I
JMJkpk52d7XsyEZU0XIfa3S3n4uV/Da5pjhzXxXPs+sWGRI5rxjW0rM7pdfNPQpQGlRKM8viVpdG
yYqiLv2YqjRjBfNHHyex//g+tlC+q11uGTNxSDnj3la6Vm5TKtIEvkqaAaPTWBa6KemWYjQHnF3c
S//mJ6oJteeTDJrMD2vJ+bS2Ilrh7u5yx3V6XAvsdAozsss9quxNUV46yCXMTOCDFq2kieZqzABX
OWF1T+/fnP+Ue8bfjv/ND4vS4VP9sCi3Bvm+j2RTm5u+bd9vtnxqquUNMbTclaC6eWNgRLp2mFc2
N3UYDubE0lbObM67D3fPN4/+Kf4BQBn4rFKN++6DJxPBirFXeaRREqz1hSLXXWr+NNmTqOVXmKx1
fjYZnbLVql/Wfnj35ngMP/4wVhdJ0zIpIFXUFWnMyquOMF27rghpFPGg80M3B5y3seUyJtPDS7CM
yUthET6tUDLhOAwZA4PKMzvVUSjjfGY3ma8eiy38d+2PLFfi7Z5O1R5GmiD5WbMmB1Kt9gBtBFut
UkWnnvCk3kPeKPHLNe7Pu8ZWk0yxWr0HvM91d2M/PISXS7DzSg3g5rwh0jBMrn++WdrLFkCzpWzV
AnOHM+YOb8HccYp8D3OXH0waQdYyd4YrkLlLSWeGzmO/hAOWEh58F3NnUOO+piL4cuYu1VdGqI+5
I43USoqIJnOHuwSx3cwdaZTbTKN1CXNH8lz5ZmS168xdaqQi04yNJwxvytylRffK3L0yd73MnQzy
wMhsxdyNgGZL5m5EDFsydwmR0wuZO038SuYuWZYWc6cpb9NsmuRpovUpQAlg2bRgC5BcT30M76mn
C8ydLu8nz/ezjDn762HuqGBDF3M3ePDsmiJt+ky4hk9/KTKyj7lLLwUEwaiPudMSJHIo1raPudNQ
+TcZiDWym7nTcMZnIvHQxdxpBGPEmdvF3KUVBGIovQlzRxTWmzB3RBGxgrkbAoH6hp1k3cydthLG
eUk23GLujhoAQrErmDvNQD4d+0kF+zZzpykHC2ANk2Q7beZOQ/VwE8rgO5i7lKa++dIjkFYdzF3K
8roAxBldwdxpkOj3AWPWxdzFJycR7pfv/H1A0501xNxpKEFGNGPWDKuZOz1YGE+5zZg779UklvBK
5i6CUdLF3KUn7SrmbnDwgDDUy9ylZ7uZu+iAONnJ3J2clS7mzrswX1iLzF3yc9pD74K0GzJ3Ea/G
BILMnYHSskQkw8n1zJ1CUWHxLZm7wasaV5ZWco25SyZtA+Zu8KrKTmmEYWlK5k5jtCRN0u+loi79
mKo0hK3iyjQzq5m7Q9d6mDs9hgeskEbygrk76aYqc6cVW2buEmrPJxn0YJeYuxfRCnd3lzuuMHN3
3ukUZmSXe1QLzF1qp4SZCXzQohXmTkjsr2HuxsOnZebuEAnRZO4Gq35h5o5ZK3qZu8GAmwHmBell
7gYDbvnYINwa5m6wqhFlYFiLiBvd/10uWOMLumS8x5P6BnOXRKh0fjoZWRjva1/P3DVm5Stzd57t
TmzJ3DHqNrl5xyhlncxdVKGoi7k7bgRbrR60cQdzR1PuxmXmTtOlvT7V1C0zdydvGTqOGTTpZe6O
m/OWSIb6DubuuJeFmTsZDBJigbkjGXNHrmfuUr2qMW/3MnOXH6BatzrozlrWou4s6Qy6SzgQdWdp
X9CdNa1wbaKvCLrzA9Omk7rTLeoutKg73CWIkf3UXYDNoTX6Muour3yZXh1E3aVGKjJNV0n0N/h2
1N1x1b1Sd6/UXTd159MF2y2puwgo6abUXUKUm1J3CdFcSN2ZIFdSd8mytKg7E3ybZzM+P5RIQrRo
NktcG9ISOnMyom6SC9SdlU3qLqWvH8NYfi1Bd4L0UXdGWzgga5Cdt2+ChEE07aPu0kuBQCjifdSd
peCOUg6S9lF3ljk4rsXjburOSjC9D9ZMd1F3xmoYo8xrUKXujHdwChgfNqDuElAwG1B3KcvFwFZQ
d8YIODPNfHPQpO6sAtNbIkeHZerurAFAFEa7qTsLZ/5ByvlO6i6pVhDFm07qLmlTCIUp2kHdpWJC
7ZcegVwHdScsXaTu5lc5F6g74waQuuPHuowd1N1kl3INdYen20+Iuks5zkGqza2n7ixvUHdebknd
yQ2pO0ZoJ3XHSFhF3cV9C8gNhWP1wQ7qzgVHuqm7VEKul7o7Ois91J1CYZB+FXVnpVkitga1IXWX
8CY1tpepu+RPAuooDJPS0ldQd54gsSV1l3ysClmWVnKNuksmbQPqLrVao6eSRwFKU1J3SUUuSJP0
e6moSz+mKs1YcbGfLLOz3Ht91N2haz3UXfJBV0lDfYW6O+imKnWXXMtF6i6h9nySQfMO6u4kWuHu
7nLHFaLuJjudwozsco9qgbqzBcObYGY7s4MWrVB3DIUrgu6Oh0/L1F2yBgvUnYHqL/4rUXepjLzw
vdSdkWCkhNHO9lJ3RoEZIQ1mq4LuTK2Y41TcBhM3uv+7XLDWF9xQfMG2qbskQqXzs8nIpdqAumvO
ylfq7jzbpd+OukvlPiep5S/236Ne9GN4zjJ1l1TowLqou+NGsNUqO6ZPWaTuHJq6NUu7xgZPZogL
HdTd0VuGQnMH5nqpO7uYtWWImqCDujvuZVtBd0zaJeqOZtQd3YK603Loo+7yk0nP9VrqzjPTyJfJ
TJniqn7u5+EbxsyWNcGq1J1v1eFQlF6TL5NJ0hl1RxtV6xRVTeoOdwniuqk72rjJ4ullUXepf7v8
1UHUnS+rCiSZZqtEC7Vl1N246l6pu1fqbkW+TDRPHXl9vkxEho3zZSLiNs6XiSi+kLpzgq6k7jzX
TerOCd3m2RwfMsgkRItmc8OwADmmep4kSOJuibpzXjej7nzww68o6k5p7LuoO4fBqDuVyh53mfD0
QkAQg/uoOwfnzVZcDH3UndMaBpGyj7pzBs5RiZTtpu6cRzDO0EfdOQpnTrSYdlF3aQXBGGGTqDtp
nNwk6k4aT1dQd46AUXdSBN1N3bkAj7NEoiPq7qQBIBSicDd15xRq4LhO6i6pVhCF8U7qzsEZWyXh
pIO6S5UeF3LwqTmDDFB3qUbSElBYky/TMTBIVyhD+/JlipTzbYNbu4JOSnWD1F1K7gOJTD1bTd05
B4b18sC3i7qLaEJuli+TB4L78mXGJ9dRdw6Bl1m4Zqw3X2Y0nrQ7Xybntpe6OzkrnfkyMyp7kbpL
fs7C0PNZVsrr82UiQ1ZQdx4Ozo9Ifot8mcxOKrNvQN0lH6tClqWVXKPuHNkk6i61WqOnHBWwNCV1
l1TkgjRJv5eKuvRjqtLwYRVZ5hRaTd0dutZD3Tm1Lnun07rMl3nUTVXqzo1lpReoO1eUD6p/kkE7
vJgv8yxa4e7ucscVjLp72ekUZmSXe1QL1F1qp4SZCXzQojXqTmt2TdTdePi0TN0la7BA3dnwS0fd
GUdRL3VnPRh1ZyTvjrqz3sMwAq2h7tL4wWEGvhl154piYUmw1hdYHq2amm9Sd0mESuenQQj6cAPh
+qi7xqx8pe6OY6T0OCc2i7pDaHoZ8oqrd5b1UXejCu2LujtuBFutHrRxB3U3UIM6qLvjrrFV0iJQ
2ZEv8+gtg5VHGO+l7o6b85ZIPvRQd8e9bCvqblDKLRTmw1lhPrxFYT5pDOspzId/88lc3LGC0WaF
+Y4DsCju6G5fUJgvXcVZSTQG41sxgswOfaeUwYA3mR1zsotoDIa1iEZ7TXpPx8pMaQDRaBtE45jJ
EiIacZ8gLzEBi0Qjw7DxDoZdRjTajGgMYyh9nWgM56D4mUyzReIY2TJGcFx0r0TjK9HYn95TOKE2
Te8ZAe226T1F1IHbpvcUKe/dZUSj92vTeybL0iIafVhI7+kLPz8J0SIFA1lI7xmwnkX3RF9tiWgM
krfTe1Ll+a+HaCRa6C6i0cN1bggPuPOuELzrJJWaenWiMWANg5jOGMEAZjSMILYzRjAwOB0mxbSb
aAzCwDgEdxGN3sLpPZHlXUSjh88WIkYP0ciW8ioGbJntIBo51otAXK8gGqMNgPqGFHHdRGNQGMbp
iRE8awAAxXPWTzQGZBo4vUSjh0pdKhRkLg24OQuENVD8JoX5HFFkk8J8EWhNjKCHSxd6R0Mf0ejd
ZINwBdHolXHLRGNKUAWJrKxZTTQGMEYw6sFpgbJricaI5jYjGv2gfB/R6IdhXXpPP4DRwqmAXh/R
mJ7FvJNoTA6I6SQaz85KX4ygV35des8gl6LBvQpiyxhBL9kaojH5k8Dr8RN1dE2MoAvCbUk0Jh+r
Qu2llVwjGpNJW0qoWQRX8SJOz58qYucOt8WwNCXR6B3aojBfarUqjV+X3jNZxrVE46FrPURjwOvS
ewZapvc86aYq0Zhcy0WiMaH2fJJBL8cIvohWuLu73HGF03uedzqFGdnlHtUC0ZjaKWGmO7OjFi2I
xlRmCl8VIzgePi0TjckaLBCNXtFfOr0n0bKXaPRw3VlGhOklGr0cYBg5rCEa0/jBQRFjDieQNxzd
/10uWOsLLk/vmZpvEo1JhErn55NxrO53fYxgY1a+Eo0nMpbSTdN70kQ/beC/0wHzzvSeVE1rPSxv
BFutHrRxT3pPGmwH0XjcNbYqcARFF4nGs7cMnTyEAfcSjcfNeVMkJjuIxuNetkU0auHYloX5epk7
j5xdX5iPIDyszO4ZvyJDg7ljTHdl9zzgAK44Y6Ynu2fC4A3mjvFrmDtsWGd2z9hOQwjdZO5wjyCT
M61F5k5D1vAwWpcwd6l/u/zV1Zm7QyMVmeYXawzekrkbF90rc/fK3PWHCGJs7KYhghhbtG2IYERk
24YIRkR1EXNHENLrQgQPlgVm7hJiOzgdIa4ySKRbIYLx9zYsQFo+8zG4HHPdtTBxXlg1z+5popr7
tTB3CmkmQgdzF4cCg+eUmsnQZ8KRBjNuDYZ3MXeHlwKCCNnD3EUQKCovxeQ518PcJRDQIxmwNZ3M
HRl1AYjjegrzRVkoPCq4dEyGKgZc+jhuNvgGzJ1CKqe3LmPuEtD86mCTuYt9I2AGVSXN0MncxXdF
CYxjRU92z6MGAFCk17KTuYu9gnOWRlXFupi7g2oFUYjsYu4O2hREoWyDwnwRiA18g8J8CWie0dUs
zB4GspLCqK4QwfFJt0V2IGEQXWLu4kTlBBYZ45XMXcRDoAEQeFqn/jrmbkQzGzF3CUx2hQiOT64J
EYxzAmLNo5+geOhl7rgStpu549KFXubu6Kz0MXfMW7eCuTv4Oe2hZ35W3+Vq5o555rqZu4M/CR0X
eD5swdwxPqlMcjVzd/CxCq7ssJJL5u5g0q5m7g6tluzUwaMApUGlNIxdX5jv0GpVGq5WcGUHy7iO
uTt1bZm5O/igq6TxKGfuzrqpwtwdXMsF5u6A2vNJtkNBcoG5m4hWuLu73HGFs3uedzqFGdnlHlWT
uTu0U8LMdmYHLVoJEbSGymuYu/HwaYm5O1iDBeYunIpN/HLZPbXpZu6CB/Wn1Vb2MncBrhhgseZr
mLuQ14bIxQWJuKP7v8sFa32hpKnHgiUN5i6JUOn8bDJiwjdh7hqz8pW5O108H5TeMrunUXiT7J4R
x3Vm94wqlHYwd+eNYKvVgzZeZO4U0n6apGZp19hoUnuEO5i7o7cMnS55FPqYu/PmvCUS82GRuTvv
ZVvZPbEIaMvCfH3MXZzVeJAXFOYjcc8o1lJ3JJBGdk8+SNZ37pdwoHQdg0Jd1B3xreyezF+T3ZOj
l0qzC9Sdb1B3nLaoO9wliMTd1B2nMHVH/GXZPVP/dvmrg6g74lVNptkqIQPfMrvnuOpeqbtX6q6f
upMcb5vdMwJunN0zIm6c3VNygi+k7ghZS90ly9Ki7ghZoO4IHnJtT9rUHeHDAiSbZ/cUVIkF6o5o
3A66s+zXFHRndKWoXvUkzIHZPY3WstOEwzX1TNTKfdRdeikgSJlgu07dETihoQ6D6KPuCHyhVAvF
uqk7MkgYZyBd1B2Gs05qgVgXdZdWEIzhNwm6G2wgmwTdDVaSFdQd9qD3OFiFuqk7AgfvDVSgnqC7
owaAUWw3dUcYGAw2EI86qbukWmEU3UndETg3rBqs36AwXwJyaovCfEEhaldQdwRxOP8uE31Bd1E/
2S0u7Y5lWRapO2IdnM5W69XUHVEKxjNqu6A7KYjeLOhOCsr6gu5EynK4hrrDFoxCFI6I3uyewg6q
O7unsJr0Zvc8Oit92T0FHcgq6o5ovJiEFokts3sKitEK6i61Dh4XBLZFds+I47ek7pKPVSHLyJiQ
s6R3kknbgLpLrdboKRwELE1J3SUVeXVhvkOrNWkIHlaRZckyrqXuSJb5FKbukg+6ShpRye551E1V
6o7IYZm6S6g9n2TQSi0G3Z1FK9zdXe64wkF3551OYUZ2uUe1QN2ldkqY2c7soEUr1B3yVF+T3XM8
fFqm7pI1aFJ38RGjfmHqDg0u9FF3JJUEB+ssDz70UXcJBi76zGd7pAXq7jB+cJiBZi0mbnT/d7lg
jS+MHt8ub75B3R1EqHR+NhkPN3uvz+7ZmJWv1N0pnyUKmwbdBWs2CboL1vYG3TnMhi7q7rgRbLR6
1MYdQXd2lkNjadfYbBKTjuyeR28ZcNYsI6iXujtuzlsikenuemkv2wq6Y8GTLQvz9VJ3OujhgsJ8
BDHH11J37JQBoRp155Fwfed+zIL3pj2Spou6Y1o0qDsur8qX6W1nYb7YTkMI26TucJcgvp+6s7A5
TKN1CXWX+rfLXx1E3aVGKjLNVolwaMuou3HVvVJ3r9Rdf75MNTC/ab5MNXCybb7MiCi2zZcZEfWF
1B0dxErqLlmWFnVHnW/zbFTlVzOTEC2ajSG1ABn8zMkIeoyBamJy0abuiCbDr4a680EMqIu6o2BZ
3IihUZ8JTy8EAiGU91F3NPgGSOij7hjIUnnvnO6j7hhRMIgX3dQdYxbEGcqIxip1RwXcoUG5LuqO
KlgOTtgW1F0EomgL6s57ZIcV1N2xZGAdyfFu6o4JkAIMVPMe6u6oAWCU0E3dUQ/S2GGS1GiBukuq
FUSRqpO6S9oUQsGUb1KYL85luklhPu81WkHdUQnGowalQ1/UXVAbbf2V0svUHVPwRFWDWE3dMQre
L0jEz4b5MgWjm1F3YZCqj7qLO2exirqjFF57RuFe6i4+67upu6CPwXEd1N3RWenMl6mHdVF3yc9Z
yG+p9aZRd57PckctUXfJn4SOC7jnW0Td+XRYuyF1R8f69QVZllZyjbpLJm0D6i61WqOnkkcBSlNS
d0lFXl2Y79BqVRplV5Fl1IfV1N2haz3UXfJB10jD8FBSd0fdVKXukmu5SN2x4rJi/ZMMmspF6u4s
WuHu7nLHFabuzjudwozsco9qgbpL7ZQwM4HNMcFnkS+TCY6uibobD5+WqbtkDRaoO0rML5wvkzrq
e6k7ikF7Tx3zvdQdJWDabmqNX0PdpfEDzyrpGLEMMnGj+7/LBWt9QariC6ZN3VEsa52fTkZKtd0k
6q4xK1+pu9NgM+Q2zZdJySZX7yilqpO6IxrrLuruuBFsZYo8aOMO6o4Mg+6g7o67xlaTSPIO6u7o
LYOVOhTtpe6Om/NWlY0QeAd1d9zLtqLu3KEUaKswH8kK85HrC/ON26PQVZgPza+wOGPdlpX5jiOw
KC8jRq6vzEewEGuDBLHgssE0imD7IgxGHCjBTHC8dh6n8hkkmG0wjQLBTGMH1Sg0EjWqkRX0Xmyo
IQVvl+brkgQzgGtUpTActt+C2TnXyPu4xtTBXf7yzlzjUL6UikyzZTIgt2WY4LjsXrnGV66xP0zQ
UbZthk9H+cYZPiPixhk+I+KlGT5T4PYqrnG0LS2ukQ8L6Ti58pm+T0K0eEFuF+hLbtksF4G0Qi1w
jQIvZfgMkv56Mnwa7lgX18gJmM/McN8Z6Z9eCARCbCfXmF4KCOJwH9fIHZiOULsyqq7ONXIPXoHV
A6XdXKNAFsZhuItr5GwAMagkXVxjWkEwRk+YIF+Iz4pAxPRwjULYZSC/gmvkjQyoqSZPL9coCGng
uK4MnwcNAKEMlfA+aIuZalHCOK6Ta0yqFUTBvpNrTNoURCFmg9p8EUjM74xeWJsvAqGsWuDC7Gnk
vo0d7+MaVVB2iwxBahrHDHKNgsGpaK10q7nGVDsVxFNmuwyfSli3WYbPuBcxfRk+FfFmFdfIMbhq
FAlDb4ZP6Y5RkT0ZPqV7iXpcyvB5dFb6uEZpJVvFNSY/ZyGJ7sCHLblGOQjazzWO/iSUcJgOaguu
URIntuQaOalyjWkl17hGThe5Rm5pxbCWnl2NT0seBShNyTVyrq6vzXdotSqNWsfuJcu4lms8dK2H
a+SWrZPGhTLD51E3VblGPtY2X+AaE2rPJxl0cIsZPs+iFe7uLndcGxk+Tzudwozsco9qgWtM7ZQw
s53ZQYvWMnwGaa4JExwPn5a5Ro4XuUaOzC+d4XMwupdrZAE8cLWDFb1cI0dghIiNDtEarpGjBtfI
QpNr5DTnGpNgrS9wVXxhgWtkQdY6P5uM3A+bhAk2ZuUr13iOseObZvi0Axq28N8torQ3w2e0111c
43Ej2MrwedDGHRk+jeWyg2s87hpbTZ480HaGz6O3DJ3piPnFyBbXeNyct0QS0+thS3vZFtcoBrZp
bb4+7i62Kyi/oDYfVois5e7SNWw4wecgdd+x34gDpSGShvRwdxGDtbi74QruLkqBPe3k7oYWd+fb
3B3ukiT0c3cetIfjeF3E3Q0ZdycPnmiNuxsbqcg0WyZIsi25u3HZvXJ3r9xdP3fHgyGbcncRUGzL
3UVEvS13FxH9Zdwdlngtd5dsS4O7i4ht7g5L5HN9j5vcHZbML0AyNrvRpDFdSPGJ5WDb3B0j/lcU
J+iY60rxiYUG4wQd850XcNILgUCER13c3fhSYBDbxd1hyQMMQmwXd4elAH0Sy6sFLKrcXZwzBMap
30sq348FEyxajGgPdzeuIBjDbcDdpSyH82yPF3J3Ccjpfu4OCwMmaTRmkL3cHZYaTnVrNO3h7o4a
AEIZ8qSa8JYNSwr3agiyj7sbVSuEolAndzdqUxBlnj7xwup8EUgitUF1vgjEuO7n7rBoJDhmU4qk
leJT+2GTOEHt9XJ1PiwtKHKcTXItd4eldDDeNO7q2jhBra3aLE5Qa0f64gQ1R3INd4fFAK4anRLC
d8YJasZ4d5xgfDj0xgkenZW+FJ8as1UpPkc/ZyEHs5neEr8+xWfECyu4u+RPQgcG2tAtUnxGHLch
dzf6WCVbNq7kCnc3mrTrubux1Qo/NXoUoDSolMapDarzja3WpEm+yQq2bLSMK7m7Y9c6uLvRB10l
DQ9lnOBRN9W4u9G1XOLuRtSeTzJo6RbjBM+iFe7uLndcYe7uvNMpzMgu96ja3N3YTgkzE/igRSvc
HRdQKrY+7m48fFrk7kZr0ObusFC/NHfHBeGd3B0WEuTuOJ1V921xd7HTuAETVnB34/iBZ5VJXJiK
O7j/u1yw1hecKr7Q5u5GESqdn07GFLy+CXfXmJWv3N1psO1At+Tu2DCtWnc5d8eoNp3cHaOmK8Xn
aSPYavWgjTu4O0ZCB3d32jW2knQEJTviBI/eMpRzI8wLsje4u9PmvJUfhtoO7u60l22l+BzwGGi8
WXW+3rg75TG5pDofHsZ83KvIu0HRBnlHmKV9534JBwoDZQ53kXdDXk9nRhlJchV5h/3LNZI2eRcb
akghm+RdT32+uKhEN3knJWwQh3mS+G7yLnVwl788iLxLjVRkmq4TpTjeMsnnuO5eybtX8q4/yacR
QW6a5DMCmm2TfEbEsG2STyMRvZC8U5avJO+GQTbJOzUrgFBh2pQx+fmN5U2iTQWzABnwPD2f536B
vBsYbSf5FGasZvcrqc8nCOZd5J1iYM4XMU0i3zTi6YWAILwv8G58KVDhHU9VH3k3IAuDsL76fHjA
BgRRs5pvbfJuoCDxxqXpI++UhMsRSdtH3qUVBGGkXNxbkHecGbIJece8X0PeJRcC6BvzhHaTdwNc
HTLihJ4kn0cNAKEYzLrJOwVXHUzj3EneKbjSGOOcdpJ3SZvCKG6T+nyMabJJfT6GFVlB3kUPFOwb
PqZJXiTvqLF4kyRBxppl8m4Q4ESlOoTV5N0AF3GkBrntyDsqA9qMvItguo+8o2S+ehfJO0XB+U4J
db3kHcXCdZN3FEvZS94dnZU+8o54oVeRd8nPWUjxpAa3JXlHlJYryLsBLnpLpDNbkHdETknr68m7
5GNV6LK0kmvk3WFXfDV5l1qtEVTJowClKcm7pCKvr883tlqVxphVdJkqixcukneHrvWQd8kHXSPN
gGxJ3h11U5W8S67lInk35PFowCcZ9FjovE3enUUr3N1d7rjCST7PO53CjOxyj2qBvEvtlDAzgQ9a
tJLkU3oTrknyOR4+LZN3yRoskHeKyF84yad0wfWSdwqDB67SI9NL3ikMlwnWfk2Sz3H8wLPKJG6D
izu8xFyw1hdUzval5pvkXRKh0vnZZOTEbZLkszErX8m702AzYbZM8ikx36a+Nh7zF/Yk+RRmMF3k
3XEj2CpvbLTsS/IptBs6yLvjrrHVpJ7eQwXJu6O3DB0MSat7ybvj5rwlknSqg7w77mVb5B32VGxZ
n6838M4NTF1Snw8brNeSdyauAjhrZpCo89wv4UA1MiSWfZF3jrTIO3NV1kxvyvg/gLwzDfJOoTZ5
h3skeTkkWCTvFGpE3jlyGXlnVD5vEBx550hNpnniAyO2JO/GdfdK3r2Sd/3kHWMD3pS8i4B8W/Iu
Ig7bkncR0V1I3ukx5c4a8s6MO3uYvNMctZk2TfNbp/qUgQcg2rRcCObTks/dDEXMAnmnrWxH3slh
YL+erJncOt9F3g0OzOzIrfd9RlzDqR15SkvbRd6llwKC8KGPvNMD6E6wwcg+8k7DsReGDbybvEsX
+EEcTbvIuyGAZ+vadEbeabjmVMQIm5B3Gku8CXkXgdwK8m7wAs7c4EI3eacdhXH80BN5d9QAAIry
zHWTd1oIGIfrTvIuqVYIhRnTSd4lbQqiWLVJhT5pqN6kQp/E82jLBfJOI5Bel1jTPvIuKagtNv9p
y7NM3ulA4esJkq4m77T2MN70SvK15B1nHm9G3kUw00feMcPWkXeDQzBxzrvJO4ZNP3nHsO0m747O
Sh95RxWVq8i75OcsUFuzQNMNyLtZwOkieWcwaBAJn+TFvoa849Ow5OvJu+RjVeiytJJr5F0yaRuQ
d6nVGkGVPApQmpK8Syry+gp9Y6s1afRYAa2fLtNCrCbvDl3rIe+SD7pKmgGV5N1RN1XJOz0Gci2Q
dwm155MMWvtF8u4sWuHu7nLHFY68O+90CjOyyz2qBfIutVPCTAU+atFK5J2hCF0TeTcePi2Td8ka
LJB3g7G/cOSdHkRvhT48aAWn8pe9FfpipxtZ5p1dQ96l8YMDDcb4TZCLG93/XS5Y4wujx7fLm2+S
d0mESuenk3EQTG8SedeYla/k3Xl++U2zZio7uQR7TdZ7SkRn5J2ilHWRd8eNYDPp+MD6Iu/koFEH
eXfcNbaaRIh0kHdHbxlKcY6Q7yXvjpvzhkjJ6HeQd8e9bCtrpldELFToo1mFPrpFhT7lBeuq0Ifn
dlAZRLat0DeOwHKFPuzwJRX6rFqd5dMK3+AaiaCu75jSCrD+BxHMdHGNVrSyfCp2Fdc428A0ucbY
UEOKocU14j5JMOrnGgfYfltxWZbP1MFd/vIgrjE1UpFptkywRFtm+RyX3SvX+Mo19nON0pBhU64x
ArptuUZpKN6Wa5Rmngx6BddotF7JNSbb0uIajcFtYtDofJ+dhGjxgsYv0JfGiRlLQLQNC1yjJb7N
NdKA/a+Ha6RGky6u0XCwHhGt3LIBLgxpDYLoQfVxjemlgCBl0vA612gCmHyGDjz0cY0WIRhEkm6u
0RKw5iBVvC9Q0EgHY4g+rjGtIAhDYtvBNUq8lGyESqI7uEZpzBKQwGQF12gESHPTrOxbk2u0FJ7C
zHVxjUcNAKJMo08WuEZjwVRMlNrQyTUm1QqiTC+NNrnGpE0hFDKvsnBxhT6Kld2kQh/FmUQLs0eB
Ny0o4rSvQl98MmxxVkHCJDAb5BotBycqCXx9lk+LQANAPEbbVeiLaHqzCn3RyRJ9FfqIw2wV12g4
BQfEWNdboY8YZ7sr9EUHhPZW6Ds6K30V+sig1gUKJj9nYeiHWR28qyv0kUnsfQfXmPxJ6PUopbeo
0Eckk1tyjeYlF2S+kmtcYzJpS+we5hXDWnp2NT7NSAdLU3KNSUVeX6FvbLUqjUar2D0zu/PXxzUe
utbDNSYfdJU0AZcV+o66qco12pEgW+AaTcCo55McOixW6DuLVri7u9xxhbnG806nMCO73KNa4BpT
OyXMTOCDFq1l+TREXcM1jodPy1xjsgYLXKOh4RfmGoXn3Vk+DVySnc+dpybXaODK2BxrtoZrNPlV
yFzcBnU4uv+7XLDWF5QtvhDaXKMhptb5WZZPGdQmXGNjVr5yjefZLrbN8okc2STLJxo1UleWT9TJ
NRq7uHUK2PdxjTQQ3cE1HneNrSZn2f/BCn1HbxnaX7lAe7nG4+a8JZKd5ohY2su2uEZCg962Ql8P
d5d25J5eUqHPBbWWu3NjATYoySfSqjPEwHmoLk8EGWwXd+ecbnF37qokn2goT9kA7s41uLuBtLk7
3COJ6I8THAhsD9N4XcTduYy7c4dSf1XuLjVSkWm2TIjFW3J347J75e5eubv+Cn2UaLRphb4IyLat
0BcR1bYV+iKivZC7c5is5O6SbWlxdw4PbaLNofyaXhKixbM5phYg6fw2KgrjKX8Tc0DtJJ+cvsQa
/vJJPqmQfUk+rQVzZlGheKcRx2BOQmLLArd17i69FBgk9HF3joOBP4Qy3sfdOaFgEE67uTunwGgv
bJHt4u6s5zDG5DC8xd2lFQRhGOE24O4SkBw24O4ikBZ0BXdnHZjkE+ssdLHF3bkBTIg5Zp7qSPJ5
1AAgChXd3J0jYGxeymLZyd0l1Qqj6E7uLmlTCEV4uUmFPsyd26RCH+Z+TZygDeDuAzPN+uIEMTNo
izhBTAe9zN05A09UqtVq7s5J0ADEDeOGcYIRzWwWJ4gxl31xghgLvoq7s3BK5LhN871xgjgdlPfG
CaKAWW+c4NFZ6YsTRM6ZVdydG9DC0CPnN40TRHZSy2OZu0v+JHRgYLdJ8onMlJ28nruztprk043x
RRV+x+EtuLvUao2fSh4FKE3J3SUVuUGFvtRqTZrkm6xhy5JlXMvdHbrWw90lH3SVNHwo4wSPuqnK
3SXXcpG7S6g9n2TQYx2ZdpzgWbTC3d3ljiuc5PO80ynMyC73qBa4u9ROCTMT+KBFK9wdQWN/L+bu
xsOnZe7OmsUkn1b/0kk+HWG6l7tL5c0A/ekIV73cnR3AHChWrIsTTOMHxxkMzSSfo/u/ywVrfSF5
fLu8+SZ3l0SodH6aGdDSjSr0NWblK3d3nl+BbZnkUwhBtvDfuT2GVy8n+eTW9iX5PG4EW61SYvqS
fHJKeyr0HXeNrUoKwzRTBBgnePSWoZwbg5a93J1bLBvNEJId3N1xL9tK8okUM9tW6OuLu0OJy7yk
Ql+Qdi15l1LSwIF31BLbd+4XBBhzTi3VXeRd4L5B3g3iqsA76kXoI+9iQw0pTJO8w12STGLwF8m7
RsnaNF6XkHepg7v85UHkXWqkItNsnUhMtkzyOa67V/LulbzrD7zDImyb5DMCbpzkMyJunOQzIl6a
5NOvDrxLtqVF3vmlwDtfBN75hcA7vxR452eBd9J7OuAF8i4Q1STvfPDHO62/BvLOB2NsF3nnKbQJ
ixi204h7OPDOCqb7yDsPB95ZwUUfeefhwDvsMe0j7wIceIc9Ed3kXboSB+EMRnWRdx4OvMODFV3k
nYcD73BWY+3iwDvMxbBJ4F10hdYE3nkGhqglr6qbvAsUDJJEdr7NAMi7kwYAUQzuJu88HHiHbJ6e
E9yGeTjwLrpKtpO883DgHVJ82KBCXwSi89pyF1fo0+uSfHoFMmG6N8mnDwNXG2z+I870EAEi7wJn
oMJms0I9feRdgALvIh5HZjPyzgc0iQW/krxLYLaLvPPeMrmKvPMUug4QsY4XOZfJOx83a72Bd+nh
IDrJu5Oz0kXepYfdKvIu+TntoXeB0g3Ju4TnVpB3yZ8EXo8L04C5y8k7TCXdkrxLPlaFLksruUbe
eSa3IO9SqzWCysuGNCV555cD73oq9Hkg8M6vDLzzFwTeHbrWQ975lYF3vgy8O+umKnkXegLvfBFm
V/8kh14KvJuIVri7u9xxBcm7l51OYUZ2uUe1QN6ldkqY2c7soEUrFfoQs1dV6BsPn5bJO0/xEnnn
sfuFyTtEbXfgnYfzmiPqaC955+FCf4ioVeSdz4v95eI2uLjR/d/lgrW+UATeeeza5F0SodL52WTE
imxSoa8xK1/Ju/P8mteouZa8Q4izTfz3cAzhXCTv4qNs6CLvvF10q/08BQVI3sUnMesg7/xC4F0E
ssEuk3cnbxnaXKRrO53k3XFz3hJJW91B3vnlwDsq9cYV+vrIu7jfDJdU6CN45i72kHcEUwpH3lnM
eN+l/RGn/nojiKA95B3BZGiRd+GayLsoxcv97QXyLjTIO83a5B3ukUT1Z83UDDSI43hdRN4Flc0b
SiHybmykItNsnQx+2DLyblx3r+TdK3nXH3mHqPebRt6l2PRtI+8iotg28g7RoDvJu9xSIGTXkXej
bWmQdwRh2rY9KR14/oltEW0EqSVIOcwj7+SYH7KJ6Xg7aybhg/71ZM0kGJsu8i5Y8ICf0DJrdd2I
pxcCglQ8AVkFkUMDpC/yLr56OGRJloa8St4RNHgYRHVnzSTIwjEcg2Fd5F1wcIcGS3rIu3EFwRh+
m8g74s02kXckyBXkXWiMMUW8l7wjyMMRfJz4nqyZRw0AolDTS94RROCYOc5UH3k3qlbogMUL3kfe
jdoURJnlkL28Qh9GZtikQl+UyK4g74IHVzoaXOiLvIvqwmxxcxcNgS+SdwQjDEceEbKWvCPICBiP
ou0i79D0Lua1kXeIH2njxcg7xFdG3gUDxjojLmlv5F00Z7Y/8i7tXHoj7+QxmXVX5B3FYg15N/o5
C0NPCdk08o4S30/ejf4kcGAQLB02IO8iDtuUvAsWV+iycSXXyLtk0jYg71KrNYIqeRSgNCV5F7zf
okJfarUizeibrKDLRsu4krw7dq2DvBt90FXSqFBG3h11U428G13LJfJuRO35JIM2YjHy7ixa4e7u
cscVzpp53ukUZmSXe1Rt8m5sp4SZ78wGIGsm5WPuvMoh693Dd7f2zeRvYPTdeAC1TOAli7BA4AWN
f+HMmZRS0UvgBeXgTNmD7iXwwiBhmHkSgCUCL40fHGygmsF04xZglwvW+oLPq0mm5psEXhKh0vlZ
KKjGbJPou8asfCXwzqtf4S0zZ1Lk9RaZMykKrDNzJuHK9xB4p81gK803Py7axcyZhGu1TOCddo7N
zOLTfAlg9N3RY4a0hHShk8A7bdBbIiU7v0jgnfazDQIPR7FeuHj94flh1P23D/cf/egt+eiDYHFl
e/edv7n/8M74xzfZT3Sv1Nvxv9nSNqnQSX1pf7L/b1H/aBM/mmDtb5/25uHhbv/onz883u+jH/rB
7x/C/iBbLvPu289vns3NO/0ctdhN+HB399EU7LDQ/uLH97c3qUdJwmH/5t8lYd7sBdv/C0rD9T+P
j8U3ers/OoWCHT98/+Hp+9uP4zCwPcl+5W5/PP7Nxo3LUVv9RRT88Pj56f3+06en2+/u988Ps67+
5VM0r/4mPXzz/HBzF/v6Hw4YUY1/Mns/HpvZ+3nWTz/EV3L3oOMyurt7M/0r3VPE3x7+6H8dP04a
oy8lMG/jki5LM8Rn2OyZl41o+UJOku3LET0MET0N3Tgeh98U4pyf/PZm+IiKE1gCB75xejfv3t/G
tUbmTf3Tu/cfo5/+x35Ek2/3/FLhWCmcagvHSuFYQ7jhRbg4iA92tgY8J6h7JIAeSDPtQafgANaY
wWWOFR4ef9gDs+Lh3t883ya/AejUPz3c3p9wHr1f1/epvIe1fcEbPb2Qw8tQx1c89M+/FS3TRsvi
2LI8tVzqCE5AHXEa6DfFz3RPBvr28Mdl2kKYqSawVW3x/7P35k2S3Mid6P/5KdLaVra7T71k4Agc
GolmPWRppk28ttnUzEhPlgYgEGQtq6tbdfAw7fvuL4DIAwHAEYjMINkzLI1mmp1EOByOwx3+c7jz
SZthHdxd/7jzDoa0rZBh27tsm32moMPpM4wkpDaz2g4S/EFdP2yvjuEkpm2VLK8ork/zCp8ULj7g
1h6W7Y36ZvfNQSfQ0gKwBsnDAkBFPvzwD3wMl/HTAYfLHdDm0AE+98ATcnrgoeaDwQIssus/qTzx
HDl0wXnMdMoeLrPH9DL2yIm9+WXiCd7amHu/LN68/X472E007GXfx8CAqF8CgY0y7WYwUT683//z
sBmu44HNz9dwfB0Xmr9bsulfZUhdjNTlpAltVhjIcL88YyDhzMYDoem/uP7Rk3D/Miarwm2kvG8v
nDa0n7bWT9t+Cre/217dds54fbgbjFj747u7D56m9H2dUtLkd+I4pae57NXN/WQyhxuMU8X71tWz
cOmQ/ffOMx0SSIcLKAL/Hum56x+xJZ3XmjJMA6aMP48P0iLbJYu2tu+phor6bg59o8x9BE10L6RD
u0BJj7QYbFJoUtorw+2ancZ4+/buw7tQQdwf7AaROWvYSUWULJlEgy4ZHmBpBuG+E0vzm535ydzY
+2fTvwzGJfY30uGP82xM3Z/cPQ93Dk3V9ubZtM2pwN+H+H77zPlCGIHMwQNz5QU4VkGZWAaRD+Bg
Gbg5QR/Q4CbpnA7DeG4+/MEPnG+f/bdePagbZ6Xi/36vZ3zdw1J89tn1/f317TfbQTbuj7+7f/Z8
m0rl6MTYs1A/JH+ExF6NCkl8//Dh3UkJjQvszqqb4SzhnGPEXPYJ2nD0u62j9k9t84Eb0kl//XCX
F5IYhNRd37+7UT8NQ302NPhfhN5v/67ptvvp+r/+L7fjP3xA+u1jVijPU+aHZfePzXM3sOf3jH70
fPun4a93H23/yyNS/x+41jsNrfXRjRT84zAEB4H5P85b5z2dXed9c0TDR6E/u70/4OD5le66nCwK
/1lCcv5eM513d805TmS4D/AHVEL7gJAz9sHLWw9Hg/tglFq4DxwLS4fsm+BGcjRcpPcruN2vYOdB
/yC7ghdSdyHtzZ66OFL326Oxf9+w2T1CKLRH3G6YbIzxH1m/fZMV2POUY7cp0LApTpujcdGC4Obo
G5vbHMOV9N7e7ezd3du7gfV7t0syv5FBBt71MPxx1nbpMY+2grbfXN/uThsibEza+b1F0bTNnf3P
xzE0O91ayYi2gJuuMahvJ1aAo52wNlHLkxZN5/IZHVsAHrVx7I6R51DnsDtt0myhydB59icNUxHw
xk7Je/levXr1/zaoHf6LX129+OQvh788KwrDF3EoC0Pdvdnd2Xc3Pz2HuCjJImh2wA4+vPML1alx
t9TGA3+KH4zMJmeBX6S5vTxSm+zlj/949fG//MN2v+y2bx6H/9F2+Pv/GWP6YsQidggL2uDiSvML
HBbuQMCHwJWFez8cBLsH++PDrru+Gxh7DrFQcN+GzZJhWCXQDA/O5E1nePJlofewWcar3unMWv39
X15f7V5d/e+vr756vXv9xe7rF69eD3//8tO/7K4+/6SwYg8HbkFjWKNsucV0Hd0/6pOCANZdqINA
J/xoHTyHhl/0v5+apSLsqZ3p+526v09Oq8mHpc6DZqlWooBW2nf4bPLPg0513jb/R70WKoxnW7zv
teqMO+3+s2nLqV1A2+lZ8urqq68/ff0P2y9ffPWVMwSmJoDV42Pa6XGSSpLxNMLj3bc/3V8PHe/u
fhwk+ajuHvw/kS1qh7HI7QJdflF4hx1ux7vb8ku1ux939tZhzOWHagP/udiOfQjIcCvJh3+04Yur
w3OvIGhDWjGpIfb7l693n7746rV7yyS3aHwQicbwDPef+G2VHBOJHL//44tP/zkkgMeoqZBCFN8n
fCRR9DIoPCRMktsCC26zL4MOzxplg4EHphNG5nKzIvd+N/O804fU4/h9p+s0H1Qx0NHpO5dcIIQb
GEwjKBui1aN7R/x4+7DnZcq2CeKc9bv73f3DsAdyFme3Qo4rR8fyCZ3d0Gl2fGCU20CjDwK59zEn
fMqvaJogSdLt4z6QJ2rSh6HL4w7MBB0LDgbBDERQmIX7x5xYuiQr3HQx8Pzj4opV54Jwwt4P50Mg
z7AbcAwkkOdA5Y31Im1ieVE0afbuzn5//fbxPtu0mzS9/+nW5Jq1+tRssE36Y2x7Mp1MnlpOwuUD
TyERBjUfuuDB7+3tw/bWfuMiVMLJ2M955it0+Ord2/voq+Hm3LPsV/tvPhwmLmXjefpbFE/s9vDx
BbZ7sZrs4cy5Eeo0V6i7oNMejjrtYa/T+HP3vBe/R0ptVqOBCouGCuvhxxmNph/vf5ootEF4UkEK
bRASoNHCtaSDIkr6+gE8ZYdLWNTy+razP+aOJBMUh/IsZzbNOiexaGyYbfC47SaElM8SOUcofPmU
nkD71d4yjcETCIWndT9MiKMgo4Gjhed1iWeEgvPk4ceDmMO9hYjJWt7DPU3debv78E/OYpWj1S3P
8f0IdEor6N396vujvz9sxaatdL7V6ZUTFMIikMBhm++ybWQzFzgnghSZrs1tto1GYZt3+Tb9pI16
eLB3eWoBMAIE1AxLICiEdm9tKZZmP4ela85eEmWvEeqq4s72ki/S0pZU0vLSL9MifSUtS2fH2KS0
Fka07KcvjGhpP2hRWfoZ3EqAES0DOXx2wM1+70TskTJ7nCxjjxbYK8LXU0n8LNEO09EsiEM4iTMX
iPB82/x2RtxPRzzfabXjJF6eYTCAW6eHBUvr99OCvk1X6Bsd+sbbNU+Gtn4k8ye3s7Pvs1uSrXxi
8PoTY15JwGyLcujeXqseIq0e3/kGVQGfj3GExtDbYOCwWVqoipZ7OTVPi9bRQjW0cB0tXEOL1NEi
NbTaOlq0hharo9XW0OJ1tNiJVtZB3DV9FKCBGKMtjoa9f6uCiGwoxqTGh5wzRuZZOIQX7yPN8N+4
tj2ez0wcjiZZf6L6UbU1tmM4DP8VSeY3c1RwOILy/lFfx1bUKJ+/eQspnTPWPM3ZX92coac5+6ub
MwwH0f4GpUEW3sptbGTlHwsdo9HbDzh6vqX1oy5aYOUXSmof0+76nA1J3nPH5CkkObEkjwsisIZc
4pKj9CT8XgK+A4eyaeoj9V3r3976pJndSjBn4je7Y1tAIvw3KxF2qf8g8tMsegZ0zmO5YSvj7LEj
BWnGCzHimaOHnI4ejquOnmBh8AwXZNHxQ37ztsPxmfy7t+/2lsMv7gDkh0ue+OUdgO2hb7amA5DT
SzdwlSeNt+s6ADm71AGoSA3b/Jd0AHKxngOQy/WcdqJZz2kn0HqOSYHXcwAKsp4DUND1HICifXIA
vs/g0/F8FgfdwMX2NwvFZaQh1zQQk3sobOW5DFNi1tsQ7jR5svCEuPByuSdWad0J+ZtbF6L5DbmC
5qWBFruCyEJXkMRnuoLa811BEte6gmST3a0E3K0SnXarbC7crXtilbtVot/e+sQLne38LGc7rnG2
yxlnu/xtONvn54z8xtx38xKhvzH33bxE2p/dfUfWdt9JklcVeW/bQV3QQF2QKnUB+AObCcFalUF/
86cR//Xdd5wdLiX8F3ffcXrou13TfSfbVSN75cpxepKvGtkrRYE9Rv+2NpXWzUxk79yE+GcB0YTM
XMc1WjQhyLHY/tpyD5leObPbSO64tMLEzYDQ22Nyi5kFmXL9vizImiyGywXDagXz/u7UvGD2G7XY
YdvOGVKsnVyGEm5CCf+tnnDzG2WBNp6eflNtLOX+PBwOsO0vbYbIg00kf3kUUR5QRMm22bwQgsQ5
Zl7809813Y8ujdrvj/+0fz7m/r51z7/+qRl+Fj9OckbsnwY8T8HC2Z8USX5K0rQd3qCVU1II1Gez
XL97HKz1/Uv86G8uEb4c8+HLixJ8nIjOZJAeJoQNK7HoA7RdeEDUZX7cq2lHG9clf9yvE8/NkS98
ZubLrtVxnqcVE09mqCeTj5tsMr7xYasyxt64qkhvXX2KzG9uN7Dn4x+XLISE9HZ9aWiUSGOpPCm6
kEImFejlc7p0zeESBRoaw3xY2mQhaB8GCaBxdzkywYPDo89h//s8gH//qOt3pmf6yD4F79RLBY8X
bdV0o2GZ3WiPt+O6P+RRin8YDlk01h5BZ2V6FZieUvrhx+0z9e7dzU/u0L25ybzrx+Ej8EdfAPRO
QflYBGZo9gk3Zt1clkCBuYzSDt7oXHdCxc1srplks4/GsaKzj8axxpUPwnGYWmHy2HvSyIbkflAP
5tvu7TeFd+HTtXBuMsT9DLw/yRDTHHsuy0HJzhtntGzTyabukfm4Zsu09gbXPC1FZ2mpyof042qb
MdgrH9KP67FMy9LawjL79ATPoSkr5SQMmi10zlgj6aVP/QeV3ZVoUCypZBzLGMH1JTBnGgFmhkwv
8T9zj1z+0j32XanHGnVqUTeb4bRrkZxLSmqMK03dX9/YD8yNVXfPIQKFsylsttCYyhiV+Q1J+Wxm
i9S6nGRKJZguzZS616twVk6km4qaUsOHz6HviuksT80uH4lQhZH4O+zMIXa6az6HPi0eZD0uq6jQ
f1W+cDorVQy2aZtF6URogbtm/HIL3JERGQt8//vKFrhn+sj+sqB0q0JTZEH5hqErhMolfqYOgik9
Gf463D8HqcjDEBACJjB4nDVxEZGzahNc/fjOpyTeupRbW22HhezQ0sH+3u79LmE+dt//X4vbIZKO
BJI0B4Pddo93LjO9l8UP6n77zvkIbqcZmw/76Fy4cLTIo/2GioE8VjNSsz5lNv5Lxii5648+38qy
MWcTxAmNGe/h8LY2ijTzHdW6w1xjUucOm+e43i0bTUd0pKDTDJE1Zih7gvCZE2S0SaPgDEYzMzGe
IfTIM8+fIaiFzpCz6jq8CFxoTrm+fXz48PrWvH3z7sY+2O3HyeZB8Ob5FdxptYnDX/9+5/My7j79
4sUnuz+9fP3H3SevXv7r1avdH158+dVlicOnpka+RWhWveeJwxvDOpwR4XDK3nbq5u2wfkOXbsFL
0Eo1P4zQIB+ujW+n1taEmZK3IGiWWROKZQb01WuXPf71F7t/fvnqq9e7f33x6cuZFPLhw6T8SSLL
mGQjSWMnK6EW6z1W0AmvUIWVMdbqeQ6Jobg2Ts3OFOWLjz+++vL1pbIM98xvSJajCAdZuqyuK4my
75YI+29GlGMe3d2wOj/99OqT3cd/+fjTq68ulOXoIDozYuPXEdfUTKAIMKZdfXBGx3Lv99vhsN8O
lthgRN8Pf3vjfM/bb97edPZ2tgLKr1l5QuDOQLDJ/U/3D/ZNiJtMfiFb6tL5+z/OA076NkIbhtEP
o97BJZEEacgsIEIQmgVECNKzEMZwj5qFMAgx0RgGQQ6a/vrtbXEYVFQiH6RlE7zomPb7MY8YEYah
elBhK87n8RQiplCVh7R2pzTKYVOJIjH8cH1nd9e37x4fdq70TqngW7SyzoZhxnn/a4ZhxlW5Dgwz
7pR1YJhxJ6wDw4xLfx0YZlzG7xkMk+e0ZbP+6YqaZKoZ7k5H7Xlz0/sVnlnEj9c33W6/9Z9DFOLF
G/67bKWt8XA5FyqS6JeGimz/SwM3Piv9L9mjafQv3GMnf2mpdr84ADdoiqTHTOU6xefKzv10D8Nn
EwLFunOnZkvhMywW1TlM/qXuaLPkwInLF4bfx8dN+O9+/aqJ+WNbABGPwGZkdInff1qoEaPFoN1o
fVbrnXnUTH6AUJC0ILPkIz1XUhD5Yo1MLSjW+JigibROH4fNRg+3G9qIOPlBbs+sR1kzxF+2HuVh
bNv8qiLLV5VEc6tKtAtXFT6mTXR/KSNAnRFnhhk72mRRmLHn5shX7rly20wALNeMXg4YOzJtBjDe
/74yYOyZPrLfLgOMz5yOQ78MwF+oRymX4i+v/7y9s/fv3t4O98Tbtw/bb+1Nd4Ayx5DLCQDjGTgT
xM0c5tMBkAbwDA1MamW+c4jq/eOdq4U7qP77GFn1u2L7XtSTXQpNpVZF3ktq+wRYjYyqcOGToKZL
+AC7La5OOdvHAS5sgyNo8pbwyAA6h4HQFbyAAZRjoDmHAXaeBBpgwwb9ReudnrFhP7u+v/eb0zt4
tm8GS3hYVLc23QsFldzSHEgZPme4vr2/7qzzu95d/zj6xkoquhV8XkUHtnuKtE2YKinpoFmtH36E
Xj/54vOrE0b0+uWnVx6NvRTbCEc+v2v/ZrCNqUw9VrSWSMcr+G9dpA55+3Tnkc1LISPZP8lzx+ju
493Lz3evXnx2qTxnkOG/VXl++cWwyUehfvbi9auXf979/uXnL179Zffq6sUnf7lUqOxva5HOD3JM
jxXx5dNdoehH8/3Dh3ffn1Ji5QOO+7YYOp2NS3rx1ccvX+5efP7J7msXQfHq6stP/3JZNJI1ys5F
I4WcvufRSJDggr0wnC1ebruPv/jsy0+vXl+tLsDiTjh/Gb1fkl/J3UZIwd0GTOYf3WTuN8D//vpq
+MufXr4alMbLzy6cy4zrp+hy/CvdDK+/eP3i090XX169evH65Refj6J8+fnHn379ydUnP/tx8j5L
8OQvIkd/ESHbs+T7ybAmPx6W6J9H+b7+829VsgeBZrNdUCoALxKjYeCoc3s93jzcb/9+e4w29tpw
6z1A73eQEZFdLsjIO8H1Tw927wR/lvuJbIkraO//OCvMiGh2inX5fix/ngtDibvenhudP3ZY9qA1
x2gJcSayd8qM/jM8MclQTyfVsPKkPo6ZTeIfhplk44N7dt6De2LpbK1x0tOFk/4YJElZKq2OxdLq
7LCdB4uGIrZ/SXLmExoyjV95vcNoOEvKKfeIpfUp1Dw9NpNCjSSnc7FPl4DfPaJZTWrzXda/giGZ
iKBR742iPQr5XOBgycCSXeUwPWhXBXjhs9xPbkuhcWehs3YWxc3szhrRzSDA0LHwDNxbAYPnviIb
uQq3AB5mp5zWcfwmQkSdghyU7fX3N7uB8+vbb3Zv7MO3b7v/duOidB38kI5zqlbjChn7LeT4Cdzm
qQPbKcACpjxBjK9//PAb+/C9y132HBzSYN0MNI4pZUSA6DnaqLwDNIu1TwmmDnTic2hUJQ94PPji
XNXv42hZhPvYr4/jSjkCC+lmI6a82UIVFvww7DBXO8v/cd5Ga9X8RmNq8UYrKrE5eXqewm1GBuGV
k3WO31y0zcZRVm2zgR/aFLeZYcVtFsaegNssHNJl26yni7dZGvASjKm4yQxrqmdqwSabLopwk/nV
cVgntIE3GT/ZiW/edo831m2xE7g27K9b9XD9vT39QLaI+f21IOmZ6/wDh9Ltrm/7t8Nq+tC7u7Zo
+8zcfPcsaYCCBsO6TP49Dv69fzHtMwW9e0hbkqBl56DNpAU9tCCe1kOmSRsQub6/f8w0YQEV32T4
ubM/pg35oSEexv7t421m9OLYHds+++buutvtOQ9BUjnM6gfq7k799CG+3z4bI+Mfro17dcH8wef+
d/qNGp8f3NqHQ9+DFbSdpE3s+s7f07fDv+juhom/u5+Q0E1A4ua78eHA84mF5UOlBwLq5lrdP4fo
dCc6fnQJoa4fcxVBnJggs9f9SCQc/3TknTp1Z29zXPuwCbAzyybS9md6WdZ9IOvTHA7i8PeqT4/b
BtN+UJZQx84iDXTRdU4XMcRPXY3Lcz++oJcWqQbuBZOIwn71Pt/ieFJMX5ATI+gop4Hdt8Y8vlO3
xvlO/GmR8k66yTOWu8fb20EpZV6xMCpPPE72fGawzHQwj2GSt/sDLWjlMEYm3T7YVCgWiWTPxCHC
GUvGxxw/O/5Jtti/2MLRg63xkJ63WoL9MIjeZK2WbtKmlH0tCY7e/hKx3fvJ+QWjyffnyCXpnPaL
uJwNYE6Vn7jY23d00Nvlqk/jN1NPAgc9CY4ersneD9peJvueR22j/T+fsXlCaYG5M5VRaO54YR3F
hrerzgJZPAu0OAv0/BoK4waOGSw7nMZvogwqrMhhvsrDRZtvXnb7HOR8mj4cTStXeqLHH/dtcPXw
ow+W5yT3dhdUdeFJQHtTqeII6M47ArriEdAetwTb/vIHEDn2TuH7lm2zpoAPE3l2+geybb0bvm3P
Mgbapp19Zd0GL7GdHXR7NH9mrAHPYlG+LUI1scV7pB23g8g4ENja8gviWgcZDX/8wzCf08zze/EE
Qa4jD/WDygZKVMhiGjUxnh0e+USMc46dB3rYPA1Hv9s6av/UNh+4Qe0d1dffn1DTqZQSnPLv/heh
91uXf38/X//X/+V2/IcPSL99zArlecr7sP7+sXnuxvX8ntGPnm//NPz17qPtfyF3eQQz67eonyx1
531yT+8/GCjhDx5d3qhntvvG7m4f32jrDOHJ34iv5Of+t34H/G77r+ruWunhp4DW9vp+q9++vdne
2YfHu9sxKYQryTXyFvM8s/xDwrFvbTDenXNtfM3DaAz7jiWWQVMzXk7DdGfC0u4OMSvH1tvti2G5
f3O7fXg7Gfb/8KfYzjXePbzd3Qzj/p/QXFEgEb5zSjw7/QPZjhhGDGHUHktMzt5RWi7zd5QkQjxz
vNUEihc3OQsTWZZfRWD+AWrPeJSwv3Es4eJ4YMRvBUYeMkfq8DuVwJHKznkq8PKUR+3oCQzPT99h
NoiCtUkMxRefffnF51efv95++eqLf3756VXmhB5neCZuwqvTTCDiKdrZBdS5oN3yg4NmrvrOwilb
EFB6PGMrAkpTLfwckkbxZaItZMHIS3SQ5eur3T9fvf74j029KAeb0cnKGYPoZA8eI++u37zJ2om5
G+W5VaX+2qSLzpIufpLunHQ/fvHl669fXZ0nX/Ik3zn5vvzqq6+vzhIufRLunHA/efXi5ednCbd9
Eu6ccP/06qU7H84SL/stinep03K0+kOnpbNayxXjx29qvaqOHjnfq9ryHIO0zGDmZXHBq+oItnP3
gnDMP5Ozb8L2AmdffhXvnaH11yVxznXpr08sowt00avvUTz5m1zLgJscv+TRtw8A+NBB08lNrmXb
mqO0QpS52mpHX9b9CnTCevHH5Cr3Tjbu2nk/Jq3s3b3zD69efvLvf9d0z4f//sf24z9+/fm/7IZ/
fObcW2jv3iL4o9Db5f+a+i/+C6d5WpZfKf/Kl/Xf5BH2V3Nxn5dMPawRqb8Q1vB68HgqtPUqe0Hv
rNj7SR+TrHeJ89i79PnbB/sPW3euba9vH+zd9+rmfvv2e3t3o979btu99alp7h/fbB++tW8+eDZX
IJYJko2QcxlRu0fnHA3zWjiHtTNFENriXyY8bqweOhMjZ2+dU7wQHScGQj/uukGVFALkkG80yHNQ
GbkYuTFFtaP1ANFix1bItwKI8aDLodWdVd1PQ6svw3mRLjz4nbpTbz682T77+IvP//Xq1etnwxeD
7F0pi4/pPzbDFkUfRd+pJvPdPjfC/mt2/LpJvqbTr19dTT+V/tPhQ5R+KpJP//TiZebLlOXJUD95
+YeXr79KRpp+ppvpZ5/t/uXwFRm/ynWmafzVZ+lXyeC0iL/6PP4qI009GdjVq1dfvNq9vvrzQSYY
7Qfnuxz/M/7/+Kfnf/wHFP5+an/8V4ffDh+G38VcmYnc/nj14pOrV/HSyH02EdynLz93Pr2rTw5f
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
__MATMUL_FILE_028__
chmod 755 -- build/timing/tb_matmul_full.vvp

base64 -d <<'__MATMUL_FILE_029__' | gzip -dc > build/timing/matmul_full.log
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
__MATMUL_FILE_029__
chmod 664 -- build/timing/matmul_full.log

chmod 775 -- reference/simulation/questa
chmod 775 -- reference/quartus
chmod 775 -- reference/simulation
chmod 775 -- rtl/accelerator
chmod 775 -- tb/reference
chmod 775 -- build/timing
chmod 777 -- .
chmod 777 -- reference
chmod 777 -- rtl
chmod 777 -- tb
chmod 775 -- build

printf "Created project (30 files): %s\n" "$PWD"
printf "Open matmul.qpf in Quartus, or run: bash tb/run.sh quick\n"
printf "Archived build outputs restored; no new synthesis or simulation performed.\n"
