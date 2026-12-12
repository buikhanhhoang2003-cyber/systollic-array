#!/usr/bin/env bash
# Create an ordinary sequential matrix-multiplication project for Cyclone IV.
# Every project file is embedded below as readable text; no download is needed.
# Usage: bash create_matmul_sequential.sh [new_project_directory]
set -euo pipefail
set -o noclobber

if (( $# > 1 )); then
    printf 'Usage: bash create_matmul_sequential.sh [new_project_directory]\n' >&2
    exit 2
fi
if [[ "${1:-}" == --help || "${1:-}" == -h ]]; then
    printf 'Usage: bash create_matmul_sequential.sh [new_project_directory]\n'
    printf 'Default: ./matmul_sequential. The destination must not already exist.\n'
    exit 0
fi
destination="${1-./matmul_sequential}"
if [[ -z "$destination" ]]; then
    printf 'The destination directory must not be empty.\n' >&2
    exit 2
fi
if [[ -e "$destination" || -L "$destination" ]]; then
    printf 'Refusing to overwrite existing path: %s\n' "$destination" >&2
    exit 1
fi
umask 022
mkdir -- "$destination"
cd -- "$destination"
mkdir -p -- rtl rtl/control rtl/display rtl/matrix rtl/uart tb verification

# ----- README.md -----
cat > README.md <<'__MATMUL_SEQUENTIAL_FILE_000__'
# Nhân ma trận tuần tự từng phần tử - Cyclone IV E

Project này tính `C = A × B` bằng ba vòng lặp thông thường **hàng → cột → k**. Tính xong một phần tử C mới chuyển sang phần tử tiếp theo. Khối tính dùng một toán tử nhân RTL và một thanh ghi tích lũy dùng chung; không chia tile, không mạng systolic, không nhiều core tính song song.

Phần giao tiếp board/UART/GUI được kế thừa từ `matmul_15dsp_1logic (1)(1).zip`. Khối 16 PE của bản đó được thay bằng `matmul_sequential`; đây là baseline tuần tự riêng. Top-level và revision vẫn là `matmul`, FPGA cấu hình là **EP4CE6E22C8**, clock mục tiêu **50 MHz**.

## 1. Tạo và mở project

```bash
bash create_matmul_sequential.sh ./matmul_sequential
cd matmul_sequential
quartus matmul.qpf &
```

Thư mục đích phải chưa tồn tại; thư mục cha phải tồn tại. Dùng đường dẫn không có khoảng trắng khi chạy Verilator/GNU Make, như tên mặc định ở trên. Script chứa toàn bộ source và không tự chạy synthesis hoặc simulation.

Khi Quartus đã nằm trong `PATH`:

```bash
# Analysis & Synthesis
quartus_map matmul -c matmul

# Full compilation
quartus_sh --flow compile matmul -c matmul
```

Sau analysis, mở **Tools → Netlist Viewers → RTL Viewer**. Giữ module con thu gọn để xem kiến trúc tổng thể; đi vào `u_matrix` rồi `u_engine` để xem phần nhân tuần tự. Dùng **State Machine Viewer** cho FSM được Quartus nhận diện. Cách bố trí schematic và việc nhận diện FSM phụ thuộc Quartus.

## 2. Thuật toán thực hiện

Với A kích thước `m × k`, B kích thước `k × n`, mỗi kết quả là:

```text
C[row][column] = tổng A[row][index] * B[index][column], index=0..k-1
```

Mã giả tương đương:

```python
for row in range(m):
    for column in range(n):
        total = 0
        for index in range(k):
            total += A[row][index] * B[index][column]
        C[row][column] = total
```

Ví dụ thứ tự là C[0][0], C[0][1], …, C[1][0], … . Một phép nhân 8×8 đầy đủ thực hiện 512 phép nhân cặp phần tử, đều qua cùng bộ nhân. Đây là phép nhân ma trận thông thường, với thứ tự tính tuần tự.

| Dữ liệu | Quy định |
|---|---|
| `m`, `k`, `n` | Từ 1 đến 8, hỗ trợ ma trận chữ nhật |
| A và B | Số nguyên signed16: −32768…32767 |
| Tích một cặp phần tử | Signed32 |
| Bộ tích lũy và C | Signed35, không cắt kết quả về 16/32 bit |
| Địa chỉ RAM | `8*row + column`, kể cả khi số cột thực nhỏ hơn 8 |
| Nạp dữ liệu | Một phần tử scalar cho mỗi handshake |

Engine chứa RAM A/B, mỗi RAM 64 phần tử. `load_matrix=0` chọn A, `1` chọn B; `load_addr` là địa chỉ 6 bit. Chỉ nhận ghi khi `load_valid && load_ready`. Parser nạp đủ phần tử cần thiết rồi mới phát `start`; không cần đóng gói tile hoặc zero-padding. Engine chỉ tính và phát `m*n` kết quả thực tế.

## 3. FSM của engine

| Trạng thái | Hành động và chuyển trạng thái |
|---|---|
| `IDLE` | Cho nạp A/B; nhận `start && start_ready`, chốt kích thước, xóa chỉ số/tổng |
| `READ_OPERANDS` | Đọc đồng bộ A[row,k] và B[k,column] |
| `MULTIPLY` | Nhân hai toán hạng, chốt tích signed32 |
| `ACCUMULATE` | Mở rộng dấu và cộng vào tổng; tăng k hoặc chuyển sang phát C |
| `EMIT_RESULT` | Giữ kết quả đến khi `result_ready`; chuyển phần tử hoặc phát `done` |

Nạp input có ưu tiên hơn start trong cùng clock. Khi tính hoặc chờ nhận kết quả, engine không nhận load/start mới. `done` là xung một clock ở lần nhận kết quả cuối. Reset hủy phép đang chạy; RAM không bị xóa từng ô. Wrapper bảo đảm mỗi request mới nạp đủ A/B trước khi tính. Khi dùng engine độc lập phải tuân theo cùng điều kiện đó.

## 4. Cấu trúc module

Top-level chỉ kết nối bảy khối để dễ xem hierarchy:

| Instance | Module | Nhiệm vụ |
|---|---|---|
| `u_reset` | `reset_synchronizer` | Reset bất đồng bộ khi assert, đồng bộ khi nhả |
| `u_dip` | `dip_conditioner` | Đồng bộ DIP và chống dội khoảng 20 ms |
| `u_mode` | `mode_controller` | Chọn mode, đợi TX hoàn tất ký tự hiện tại |
| `u_led` | `led_controller` | LED báo mode |
| `u_uart` | `uart_controller` | UART RX/TX và chọn dữ liệu phát |
| `u_display` | `display_controller` | Nhận chữ số và điều khiển DIG1 |
| `u_matrix` | `matrix_uart` | Nhận request, tính và trả kết quả |

`matrix_uart` chứa bốn khối: `u_control: matrix_controller`, `u_engine: matmul_sequential`, `u_ram_c: matrix_result_ram`, `u_bcd: binary_to_bcd`. RAM C giữ các kết quả để formatter xuất ASCII sau khi engine hoàn thành. Bộ BCD chỉ phục vụ biểu diễn số thập phân trên UART. Tất cả RTL dùng chung clock 50 MHz; tín hiệu baud là clock enable.

## 5. Board và giao thức UART

QSF giữ cấu hình chân của board từ project nguồn:

| Tín hiệu | Chân FPGA |
|---|---|
| Clock / reset | PIN_23 / PIN_25 |
| DIP1 / DIP2 / DIP3 | PIN_88 / PIN_89 / PIN_90 |
| UART TX / RX | PIN_114 / PIN_24 |
| LED1…LED4 | PIN_87 / PIN_86 / PIN_85 / PIN_84 |
| DIG1 | PIN_133 |

DIP active-low, ưu tiên **DIP3 > DIP2 > DIP1**. DIP1 phát lặp ký tự `A`; DIP2 nhận chữ số `0`…`9` và hiển thị DIG1; DIP3 chạy phép nhân ma trận. Các digit còn lại tắt. Rời mode ma trận hủy tác vụ; TX đang phát được hoàn tất hết stop bit trước khi đổi mode.

Dùng USB–UART mức TTL 3,3 V, GND chung, **9600 baud, 8 data bits, no parity, 1 stop bit**, không flow control. Bật DIP3 và đợi `READY`, rồi gửi:

```text
M 2 2 2
1 2
3 4
5 6
7 8
```

Nhập Enter sau số `8`. Hai dòng dữ liệu đầu là A, hai dòng dữ liệu sau là B; không gửi nhãn `A` hoặc `B`. Kết quả:

```text
C 2 2
19 22
43 50
READY
```

Các số phân cách bằng space, tab, CR hoặc LF. **Số B cuối bắt buộc có ký tự phân cách** để parser nhận token và bắt đầu tính. Cho phép dấu `+`/`-`. Sai kích thước, số vượt miền hoặc ký tự không hợp lệ làm FPGA trả `ERR` rồi `READY`. Trong lúc nhập, `M`/`m` bắt đầu lại request. Byte RX khi đang tính/xuất bị bỏ qua; luôn chờ `READY` trước request kế tiếp.

## 6. Python GUI

```bash
python3 -m venv .venv
source .venv/bin/activate
python -m pip install -r requirements-gui.txt
python matrix_gui.py
```

GUI dùng PyQt5 và pySerial. Chọn cổng UART, bật DIP3, kết nối và đợi đồng bộ; nhập A/B để gửi. GUI tính kết quả tham chiếu bằng Python và so sánh với FPGA. Có thể kiểm tra các hàm xử lý dữ liệu mà không mở GUI hoặc cần board:

```bash
python3 matrix_gui.py --self-test
```

## 7. Mô phỏng và kết quả kiểm tra

```bash
bash tb/run.sh quick
bash tb/run.sh full
bash tb/run.sh core
bash tb/run.sh protocol
bash tb/run.sh uart
```

Dùng Verilator 5.x có hỗ trợ `--binary`/`--timing`, C++ compiler và make, hoặc Icarus Verilog có hỗ trợ SystemVerilog. `quick` chạy engine và giao thức byte; `full` thêm UART mức bit. Log mới nằm trong `build/verification/`; kết quả đã chạy khi chuẩn bị project nằm trong `verification/RESULTS.md` và các log cạnh đó.

Chọn simulator qua `SIM=auto`, `SIM=verilator` hoặc `SIM=iverilog`. Có thể chỉ định executable Verilator bằng `VERILATOR`:

```bash
SIM=verilator bash tb/run.sh full
VERILATOR=/path/to/verilator SIM=verilator bash tb/run.sh full
SIM=iverilog bash tb/run.sh quick
```

Revision này đã được mô phỏng bằng Verilator timing simulation:

| Phạm vi | Kết quả |
|---|---|
| Engine | 22 phép nhân cùng kiểm tra kích thước sai, load/start priority, stall và reset: PASS |
| Giao thức byte | 30 ca: số signed35, lỗi input, restart, delimiter, backpressure, reset/disable và phục hồi: PASS |
| UART mức bit với board top | 35 frame TX, gồm phép 2×2, DIP2 hiển thị số 7 và reset: PASS |

Các kết quả trên là mô phỏng, không phải thử nghiệm board hoặc báo cáo Quartus. Runner hỗ trợ Icarus; kết quả đã xác nhận trong môi trường tạo file là Verilator.

## 8. Latency và giới hạn xác nhận

Khi không stall kết quả, từ cạnh nhận start đến `done`:

```text
cycles = m * n * (3*k + 1)
8×8: 8 * 8 * (3*8 + 1) = 1600 clocks
Tại clock mục tiêu 50 MHz: 1600 * 20 ns = 32 microseconds
```

Thời gian này chỉ gồm engine và handshake kết quả, chưa gồm nhập A/B, truyền UART hoặc định dạng ASCII.

Chưa chạy Quartus, Fitter, TimeQuest hoặc nạp board cho revision này. Một toán tử nhân RTL không phải cam kết số DSP vật lý. Sau full compile, cần xem RAM/DSP/LE thực tế, Fitter pin report, các collection trong SDC và setup/hold slack để xác nhận mapping, khả năng fit và hoạt động 50 MHz.
__MATMUL_SEQUENTIAL_FILE_000__

# ----- UART_MATRIX_EXAMPLE.md -----
cat > UART_MATRIX_EXAMPLE.md <<'__MATMUL_SEQUENTIAL_FILE_001__'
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
__MATMUL_SEQUENTIAL_FILE_001__

# ----- matmul.qpf -----
cat > matmul.qpf <<'__MATMUL_SEQUENTIAL_FILE_002__'
QUARTUS_VERSION = "21.1"
PROJECT_REVISION = "matmul"
__MATMUL_SEQUENTIAL_FILE_002__

# ----- matmul.qsf -----
cat > matmul.qsf <<'__MATMUL_SEQUENTIAL_FILE_003__'
# Board pinout/device settings: ../../Altera-Cyclone-IV-board-V3.0/cyclone_iv_board_v3.qsf
# Used ports only; board key_n[0..2] are named dip1_n/dip2_n/dip3_n here.
# UART TX matches FPGA-UART-TX/PIN_114; RX uses board ext_clk_in/PIN_24.
# Assignments are embedded so the project remains standalone.
set_global_assignment -name TOP_LEVEL_ENTITY matmul
set_global_assignment -name ORIGINAL_QUARTUS_VERSION 21.1.0
set_global_assignment -name PROJECT_OUTPUT_DIRECTORY output_files
set_global_assignment -name STRATIX_DEVICE_IO_STANDARD "3.3-V LVTTL"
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
set_global_assignment -name ALLOW_ANY_RAM_SIZE_FOR_RECOGNITION ON

# Ordinary scalar sequential matrix multiplication.
set_global_assignment -name SYSTEMVERILOG_FILE rtl/control/dip_conditioner.sv
set_global_assignment -name SYSTEMVERILOG_FILE rtl/control/led_controller.sv
set_global_assignment -name SYSTEMVERILOG_FILE rtl/control/mode_controller.sv
set_global_assignment -name SYSTEMVERILOG_FILE rtl/control/reset_synchronizer.sv
set_global_assignment -name SYSTEMVERILOG_FILE rtl/display/display_controller.sv
set_global_assignment -name SYSTEMVERILOG_FILE rtl/matmul.sv
set_global_assignment -name SYSTEMVERILOG_FILE rtl/matrix/binary_to_bcd.sv
set_global_assignment -name SYSTEMVERILOG_FILE rtl/matrix/matmul_sequential.sv
set_global_assignment -name SYSTEMVERILOG_FILE rtl/matrix/matrix_controller.sv
set_global_assignment -name SYSTEMVERILOG_FILE rtl/matrix/matrix_result_ram.sv
set_global_assignment -name SYSTEMVERILOG_FILE rtl/matrix_uart.sv
set_global_assignment -name SYSTEMVERILOG_FILE rtl/sevenseg_scan.sv
set_global_assignment -name SYSTEMVERILOG_FILE rtl/uart/uart_controller.sv
set_global_assignment -name SYSTEMVERILOG_FILE rtl/uart_rx.sv
set_global_assignment -name SYSTEMVERILOG_FILE rtl/uart_tx.sv
__MATMUL_SEQUENTIAL_FILE_003__

# ----- matmul.sdc -----
cat > matmul.sdc <<'__MATMUL_SEQUENTIAL_FILE_004__'
create_clock -name clk_50mhz -period 20.000 [get_ports {clk_50mhz}]
derive_clock_uncertainty

# Only external asynchronous paths to synchronizer registers are excluded.
# Suffix matches also handle Quartus names containing module:instance prefixes.
# Check that these collections match the expected 2, 3 and 1 registers in TimeQuest.
# Register-to-register synchronization and reset-distribution paths stay timed.
set_false_path -from [get_ports {reset_n}] -to [get_registers {*|reset_meta *|reset_sync}]
set_false_path -from [get_ports {dip1_n dip2_n dip3_n}] -to [get_registers {*|dip_meta*}]
set_false_path -from [get_ports {uart_rx}] -to [get_registers {*|rx_meta}]

# No synchronous board capture clock exists for these asynchronous outputs.
# These exceptions end at output pads and do not exclude internal logic paths.
set_false_path -to [get_ports {uart_tx led_n[*] digit_n[*] seg_n[*]}]
__MATMUL_SEQUENTIAL_FILE_004__

# ----- matrix_gui.py -----
cat > matrix_gui.py <<'__MATMUL_SEQUENTIAL_FILE_005__'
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
__MATMUL_SEQUENTIAL_FILE_005__

# ----- requirements-gui.txt -----
cat > requirements-gui.txt <<'__MATMUL_SEQUENTIAL_FILE_006__'
PyQt5>=5.15,<6
pyserial>=3.5,<4
__MATMUL_SEQUENTIAL_FILE_006__

# ----- rtl/control/dip_conditioner.sv -----
cat > rtl/control/dip_conditioner.sv <<'__MATMUL_SEQUENTIAL_FILE_007__'
`timescale 1ns/1ps
module dip_conditioner (
    input  wire       clk_50mhz,
    input  wire       reset_sync,
    input  wire       dip1_n, dip2_n, dip3_n,
    output reg  [2:0] dip_stable
);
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
endmodule
__MATMUL_SEQUENTIAL_FILE_007__

# ----- rtl/control/led_controller.sv -----
cat > rtl/control/led_controller.sv <<'__MATMUL_SEQUENTIAL_FILE_008__'
`timescale 1ns/1ps
module led_controller (
    input  wire       reset_sync, mode_rx, mode_matrix,
    input  wire [1:0] mode,
    output wire [3:0] led_n
);
    localparam [1:0] MODE_TX = 2'd1;
    // {PIN_84, PIN_85, PIN_86, PIN_87}; 0 lights a small onboard LED.
    assign led_n = !reset_sync ? 4'b1111 :
                   mode == MODE_TX ? 4'b1110 :
                   mode_rx ? 4'b1101 :
                   mode_matrix ? 4'b1011 : 4'b1111;
endmodule
__MATMUL_SEQUENTIAL_FILE_008__

# ----- rtl/control/mode_controller.sv -----
cat > rtl/control/mode_controller.sv <<'__MATMUL_SEQUENTIAL_FILE_009__'
`timescale 1ns/1ps
module mode_controller (
    input  wire       clk_50mhz, reset_sync, tx_busy,
    input  wire [2:0] dip_stable,
    output reg  [1:0] mode,
    output wire [1:0] requested_mode,
    output wire       mode_rx, mode_matrix
);
    localparam [1:0] MODE_IDLE = 2'd0, MODE_TX = 2'd1,
                     MODE_RX = 2'd2, MODE_MATRIX = 2'd3;
    // A higher DIP number takes priority; only one UART sender is enabled.
    assign requested_mode = !dip_stable[2] ? MODE_MATRIX :
                                !dip_stable[1] ? MODE_RX :
                                !dip_stable[0] ? MODE_TX : MODE_IDLE;
    // Finish the current stop bit before changing mode.
    always @(posedge clk_50mhz or negedge reset_sync) begin
        if (!reset_sync)
            mode <= MODE_IDLE;
        else if (!tx_busy)
            mode <= requested_mode;
    end
    assign mode_rx = (mode == MODE_RX);
    assign mode_matrix = (mode == MODE_MATRIX);
endmodule
__MATMUL_SEQUENTIAL_FILE_009__

# ----- rtl/control/reset_synchronizer.sv -----
cat > rtl/control/reset_synchronizer.sv <<'__MATMUL_SEQUENTIAL_FILE_010__'
`timescale 1ns/1ps
module reset_synchronizer (
    input  wire clk_50mhz,
    input  wire reset_n,
    (* preserve *) output reg reset_sync = 1'b0
);
    // Assert immediately; release only through the two clocked stages.
    (* preserve *) reg reset_meta = 1'b0;
    always @(posedge clk_50mhz or negedge reset_n) begin
        if (!reset_n) begin
            reset_meta <= 1'b0;
            reset_sync <= 1'b0;
        end else begin
            reset_meta <= 1'b1;
            reset_sync <= reset_meta;
        end
    end
endmodule
__MATMUL_SEQUENTIAL_FILE_010__

# ----- rtl/display/display_controller.sv -----
cat > rtl/display/display_controller.sv <<'__MATMUL_SEQUENTIAL_FILE_011__'
`timescale 1ns/1ps
module display_controller (
    input  wire       clk_50mhz, reset_sync, mode_rx, rx_valid,
    input  wire [7:0] rx_data,
    output wire [3:0] digit_n,
    output wire [7:0] seg_n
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
__MATMUL_SEQUENTIAL_FILE_011__

# ----- rtl/files.f -----
cat > rtl/files.f <<'__MATMUL_SEQUENTIAL_FILE_012__'
rtl/control/dip_conditioner.sv
rtl/control/led_controller.sv
rtl/control/mode_controller.sv
rtl/control/reset_synchronizer.sv
rtl/display/display_controller.sv
rtl/matmul.sv
rtl/matrix/binary_to_bcd.sv
rtl/matrix/matmul_sequential.sv
rtl/matrix/matrix_controller.sv
rtl/matrix/matrix_result_ram.sv
rtl/matrix_uart.sv
rtl/sevenseg_scan.sv
rtl/uart/uart_controller.sv
rtl/uart_rx.sv
rtl/uart_tx.sv
__MATMUL_SEQUENTIAL_FILE_012__

# ----- rtl/matmul.sv -----
cat > rtl/matmul.sv <<'__MATMUL_SEQUENTIAL_FILE_013__'
`timescale 1ns/1ps
// Board top: functional blocks remain separate for hierarchy navigation.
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
    wire reset_sync;
    wire [2:0] dip_stable;
    wire [1:0] mode, requested_mode;
    wire mode_rx, mode_matrix, tx_busy;
    wire [7:0] rx_data, matrix_tx_data;
    wire rx_valid, matrix_tx_valid, matrix_tx_ready;

    reset_synchronizer u_reset (
        .clk_50mhz(clk_50mhz),
        .reset_n(reset_n),
        .reset_sync(reset_sync)
    );

    dip_conditioner u_dip (
        .clk_50mhz(clk_50mhz),
        .reset_sync(reset_sync),
        .dip1_n(dip1_n),
        .dip2_n(dip2_n),
        .dip3_n(dip3_n),
        .dip_stable(dip_stable)
    );

    mode_controller u_mode (
        .clk_50mhz(clk_50mhz),
        .reset_sync(reset_sync),
        .tx_busy(tx_busy),
        .dip_stable(dip_stable),
        .mode(mode),
        .requested_mode(requested_mode),
        .mode_rx(mode_rx),
        .mode_matrix(mode_matrix)
    );

    led_controller u_led (
        .reset_sync(reset_sync),
        .mode_rx(mode_rx),
        .mode_matrix(mode_matrix),
        .mode(mode),
        .led_n(led_n)
    );

    uart_controller u_uart (
        .clk_50mhz(clk_50mhz),
        .reset_sync(reset_sync),
        .uart_rx(uart_rx),
        .mode_rx(mode_rx),
        .mode_matrix(mode_matrix),
        .mode(mode),
        .requested_mode(requested_mode),
        .matrix_tx_data(matrix_tx_data),
        .matrix_tx_valid(matrix_tx_valid),
        .matrix_tx_ready(matrix_tx_ready),
        .tx_busy(tx_busy),
        .uart_tx(uart_tx),
        .rx_valid(rx_valid),
        .rx_data(rx_data)
    );

    display_controller u_display (
        .clk_50mhz(clk_50mhz),
        .reset_sync(reset_sync),
        .mode_rx(mode_rx),
        .rx_valid(rx_valid),
        .rx_data(rx_data),
        .digit_n(digit_n),
        .seg_n(seg_n)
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
endmodule
__MATMUL_SEQUENTIAL_FILE_013__

# ----- rtl/matrix/binary_to_bcd.sv -----
cat > rtl/matrix/binary_to_bcd.sv <<'__MATMUL_SEQUENTIAL_FILE_014__'
`timescale 1ns/1ps
// Decimal formatting for UART only; unrelated to the matrix arithmetic.
module binary_to_bcd (
    input wire clk, reset_n, start, step, shift_digit,
    input wire signed [34:0] value,
    output reg negative,
    output reg [43:0] bcd
);
    reg [34:0] binary_shift;
    reg [43:0] bcd_adjusted;
    integer nibble;
    always @* begin
        bcd_adjusted = bcd;
        for (nibble = 0; nibble < 11; nibble = nibble + 1)
            if (bcd[nibble*4 +: 4] >= 4'd5)
                bcd_adjusted[nibble*4 +: 4] = bcd[nibble*4 +: 4] + 4'd3;
    end
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            negative <= 1'b0;
            binary_shift <= 35'd0;
            bcd <= 44'd0;
        end else if (start) begin
            negative <= value[34];
            binary_shift <= value[34] ? (~value + 35'd1) : value;
            bcd <= 44'd0;
        end else if (step) begin
            bcd <= {bcd_adjusted[42:0], binary_shift[34]};
            binary_shift <= {binary_shift[33:0], 1'b0};
        end else if (shift_digit) begin
            bcd <= {bcd[39:0], 4'd0};
        end
    end
endmodule
__MATMUL_SEQUENTIAL_FILE_014__

# ----- rtl/matrix/matmul_sequential.sv -----
cat > rtl/matrix/matmul_sequential.sv <<'__MATMUL_SEQUENTIAL_FILE_015__'
`timescale 1ns/1ps
`default_nettype none

// Ordinary matrix multiplication, ordered row -> column -> k.
// One output is completed before the next output starts. One shared multiplier
// and one accumulator perform all arithmetic; no tiles or parallel MAC cores.
//
// Interface contract:
// - Dimensions are in 1..8; A is rows_m x inner_k, B is inner_k x cols_n.
// - Load every required A/B element before start, at address 8*row + column.
//   load_matrix=0 selects A; load_matrix=1 selects B. Loads are accepted only
//   when load_valid && load_ready. A load takes priority over start.
// - A start is accepted on start && start_ready. Dimensions are then latched.
//   Deassert start after acceptance unless another execution is intended.
// - Results use address 8*row + column and remain stable until result_ready.
// - done pulses on the final result handshake. Reset aborts the current job;
//   RAM contents are not cleared. The caller owns input completeness/validity.
// - With no result stalls: accepted-start to done = m*n*(3*k + 1) clocks.
//   ELEM_W=16 needs ACC_W>=35 for the sum of up to eight signed products.
module matmul_sequential #(
    parameter integer ELEM_W = 16,
    parameter integer ACC_W = 2*ELEM_W + 3
) (
    input  wire                        clk,
    input  wire                        rst,
    input  wire                        load_valid,
    input  wire                        load_matrix,
    input  wire [5:0]                  load_addr,
    input  wire signed [ELEM_W-1:0]    load_data,
    output wire                        load_ready,
    input  wire                        start,
    input  wire [3:0]                  rows_m,
    input  wire [3:0]                  inner_k,
    input  wire [3:0]                  cols_n,
    output wire                        start_ready,
    output wire                        busy,
    output reg                         done,
    output wire                        result_valid,
    input  wire                        result_ready,
    output wire [5:0]                  result_addr,
    output wire signed [ACC_W-1:0]     result_data
);
    localparam integer PROD_W = 2*ELEM_W;
    typedef enum logic [2:0] {
        IDLE, READ_OPERANDS, MULTIPLY, ACCUMULATE, EMIT_RESULT
    } state_t;
    state_t state;

    (* ramstyle = "M9K" *) reg signed [ELEM_W-1:0] matrix_a [0:63];
    (* ramstyle = "M9K" *) reg signed [ELEM_W-1:0] matrix_b [0:63];
    reg signed [ELEM_W-1:0] a_operand, b_operand;
    reg signed [PROD_W-1:0] product;
    reg signed [ACC_W-1:0] accumulator;
    reg [2:0] row, column, k;
    reg [3:0] rows_latched, inner_latched, cols_latched;

    wire dimensions_valid = (rows_m >= 4'd1 && rows_m <= 4'd8) &&
                            (inner_k >= 4'd1 && inner_k <= 4'd8) &&
                            (cols_n >= 4'd1 && cols_n <= 4'd8);
    assign load_ready = !rst && state == IDLE;
    assign start_ready = !rst && state == IDLE && dimensions_valid && !load_valid;
    assign busy = !rst && state != IDLE;
    assign result_valid = !rst && state == EMIT_RESULT;
    assign result_addr = {row, column};
    assign result_data = accumulator;

    wire signed [ACC_W-1:0] product_extended =
        {{(ACC_W-PROD_W){product[PROD_W-1]}}, product};

    // Synchronous RAM ports. Payload memories/registers are deliberately
    // unreset so Quartus can infer memory resources; state protects all reads.
    always @(posedge clk) begin
        if (!rst) begin
            if (load_valid && load_ready) begin
                if (load_matrix)
                    matrix_b[load_addr] <= load_data;
                else
                    matrix_a[load_addr] <= load_data;
            end
            if (state == READ_OPERANDS) begin
                a_operand <= matrix_a[{row, k}];
                b_operand <= matrix_b[{k, column}];
            end
            if (state == MULTIPLY)
                product <= a_operand * b_operand;
        end
    end

    always @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            done <= 1'b0;
            row <= 3'd0;
            column <= 3'd0;
            k <= 3'd0;
            rows_latched <= 4'd0;
            inner_latched <= 4'd0;
            cols_latched <= 4'd0;
            accumulator <= '0;
        end else begin
            done <= 1'b0;
            case (state)
                IDLE: begin
                    if (start && start_ready) begin
                        rows_latched <= rows_m;
                        inner_latched <= inner_k;
                        cols_latched <= cols_n;
                        row <= 3'd0;
                        column <= 3'd0;
                        k <= 3'd0;
                        accumulator <= '0;
                        state <= READ_OPERANDS;
                    end
                end
                READ_OPERANDS: begin
                    state <= MULTIPLY;
                end
                MULTIPLY: begin
                    state <= ACCUMULATE;
                end
                ACCUMULATE: begin
                    accumulator <= accumulator + product_extended;
                    if (k == inner_latched - 4'd1) begin
                        state <= EMIT_RESULT;
                    end else begin
                        k <= k + 3'd1;
                        state <= READ_OPERANDS;
                    end
                end
                EMIT_RESULT: begin
                    if (result_ready) begin
                        if (row == rows_latched - 4'd1 &&
                            column == cols_latched - 4'd1) begin
                            done <= 1'b1;
                            state <= IDLE;
                        end else begin
                            if (column == cols_latched - 4'd1) begin
                                column <= 3'd0;
                                row <= row + 3'd1;
                            end else begin
                                column <= column + 3'd1;
                            end
                            k <= 3'd0;
                            accumulator <= '0;
                            state <= READ_OPERANDS;
                        end
                    end
                end
                default: begin
                    state <= IDLE;
                end
            endcase
        end
    end
endmodule

`default_nettype wire
__MATMUL_SEQUENTIAL_FILE_015__

# ----- rtl/matrix/matrix_controller.sv -----
cat > rtl/matrix/matrix_controller.sv <<'__MATMUL_SEQUENTIAL_FILE_016__'
`timescale 1ns/1ps
module matrix_controller (
    input  wire       clk,
    input  wire       reset_n,
    input  wire       enable,
    input  wire [7:0] rx_data,
    input  wire       rx_valid,
    output reg  [7:0] tx_data,
    output reg        tx_valid,
    input  wire       tx_ready,
    output wire       load_valid, load_matrix,
    output wire [5:0] load_addr,
    output wire signed [15:0] load_data,
    input wire        load_ready,
    output reg [3:0]  rows_m, inner_k, cols_n,
    output wire       core_reset, core_start, core_result_ready,
    input wire        core_start_ready, core_done, core_result_valid,
    input wire [5:0]  core_result_addr,
    output wire       c_wr_en, c_rd_en,
    output wire [5:0] c_rd_addr,
    input wire signed [34:0] result_value,
    output wire       bcd_start, bcd_step, bcd_shift,
    input wire        result_negative,
    input wire [3:0]  bcd_digit
);
    // One request at a time: receive, compute every C element, then reply.
    localparam [4:0] MESSAGE = 5'd0, WAIT_M = 5'd1,
                     DIM_M = 5'd2, DIM_K = 5'd3, DIM_N = 5'd4,
                     LOAD_A = 5'd5, LOAD_B = 5'd6,
                     CORE_START = 5'd7, CORE_WAIT = 5'd8,
                     HEADER = 5'd9, READ_RESULT = 5'd10,
                     CONVERT_START = 5'd11, CONVERT = 5'd12,
                     SIGN = 5'd13, DIGITS = 5'd14,
                     SEPARATOR = 5'd15, LINE_FEED = 5'd16;
    localparam [55:0] READY_TEXT = {"READY", 8'h0d, 8'h0a};
    localparam [95:0] ERROR_TEXT = {"ERR", 8'h0d, 8'h0a, "READY", 8'h0d, 8'h0a};

    reg [4:0] state;
    reg error_message;
    reg [3:0] message_pos;
    reg [2:0] header_pos;
    reg [2:0] input_row, input_col;
    reg [15:0] magnitude;
    reg negative, token_active, token_digits;

    // A/B are loaded directly into the sequential engine as scalar values.
    // No staging copy, tile packing, zero padding or parallel array is needed.
    reg [2:0] result_row, result_col;
    reg [5:0] conversion_left;
    reg [3:0] decimal_pos;
    reg leading_digit;

    wire is_digit = (rx_data >= 8'h30 && rx_data <= 8'h39);
    wire is_space = (rx_data == 8'h20 || rx_data == 8'h09 ||
                     rx_data == 8'h0d || rx_data == 8'h0a);
    wire is_m = (rx_data == 8'h4d || rx_data == 8'h6d);
    wire input_state = (state >= DIM_M && state <= LOAD_B);
    wire [3:0] rx_digit = rx_data[3:0];
    wire [15:0] token_value = negative ? (~magnitude + 16'd1) : magnitude;
    wire accept_token = reset_n && enable && rx_valid && is_space && token_active && token_digits;

    assign load_valid = accept_token && (state == LOAD_A || state == LOAD_B);
    assign load_matrix = state == LOAD_B;
    assign load_addr = {input_row, input_col};
    assign load_data = $signed(token_value);
    // Release engine reset during input: A/B writes occur while it is idle.
    assign core_reset = !reset_n || !enable || state == MESSAGE || state == WAIT_M;
    assign core_start = state == CORE_START;
    assign core_result_ready = state == CORE_WAIT;
    assign c_wr_en = reset_n && enable && state == CORE_WAIT && core_result_valid;
    assign c_rd_en = reset_n && enable && state == READ_RESULT;
    assign c_rd_addr = {result_row, result_col};
    assign bcd_start = enable && state == CONVERT_START;
    assign bcd_step = enable && state == CONVERT;
    assign bcd_shift = enable && state == DIGITS && decimal_pos != 4'd0 &&
                       ((!leading_digit && bcd_digit == 4'd0) || tx_ready);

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
                    if (leading_digit || bcd_digit != 4'd0 || decimal_pos == 4'd0) begin
                        tx_valid = 1'b1;
                        tx_data = 8'h30 + bcd_digit;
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

            result_row <= 3'd0;
            result_col <= 3'd0;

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

                                                    state <= CORE_START;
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

                    conversion_left <= 6'd35;
                    decimal_pos <= 4'd10;
                    leading_digit <= 1'b0;
                    state <= CONVERT;
                end
                CONVERT: begin

                    conversion_left <= conversion_left - 1'b1;
                    if (conversion_left == 6'd1)
                        state <= SIGN;
                end
                SIGN: begin
                    if (!result_negative || tx_ready)
                        state <= DIGITS;
                end
                DIGITS: begin
                    if (!leading_digit && bcd_digit == 4'd0 && decimal_pos != 4'd0) begin

                        decimal_pos <= decimal_pos - 1'b1;
                    end else if (tx_ready) begin
                        leading_digit <= 1'b1;
                        if (decimal_pos == 4'd0) begin
                            state <= SEPARATOR;
                        end else begin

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
    reg [2:0] expected_row, expected_col;
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            checked_results <= 7'd0;
            expected_row <= 3'd0;
            expected_col <= 3'd0;
        end else if (core_reset || state == CORE_START) begin
            checked_results <= 7'd0;
            expected_row <= 3'd0;
            expected_col <= 3'd0;
        end else begin
            if (load_valid && !load_ready)
                $fatal(1, "Sequential engine not ready for a parsed input element");
            if (state == CORE_WAIT) begin
                if (core_result_valid) begin
                    if (core_result_addr !== {expected_row, expected_col})
                        $fatal(1, "Sequential C result address/order mismatch");
                    checked_results <= checked_results + 1'b1;
                    if (expected_col == cols_n - 1'b1) begin
                        expected_col <= 3'd0;
                        expected_row <= expected_row + 1'b1;
                    end else begin
                        expected_col <= expected_col + 1'b1;
                    end
                end
                if (core_done && checked_results != ({3'd0, rows_m} * {3'd0, cols_n}))
                    $fatal(1, "Sequential engine completed without all m*n results");
            end
        end
    end
    // synthesis translate_on
endmodule
__MATMUL_SEQUENTIAL_FILE_016__

# ----- rtl/matrix/matrix_result_ram.sv -----
cat > rtl/matrix/matrix_result_ram.sv <<'__MATMUL_SEQUENTIAL_FILE_017__'
`timescale 1ns/1ps
module matrix_result_ram (
    input wire clk, wr_en, rd_en,
    input wire [5:0] wr_addr, rd_addr,
    input wire signed [34:0] wr_data,
    output reg signed [34:0] rd_data
);
    // C cache is read only after the controller has received every m*n result.
    (* ramstyle = "M9K" *) reg signed [34:0] mem [0:63];
    always @(posedge clk) begin
        if (wr_en) mem[wr_addr] <= wr_data;
        if (rd_en) rd_data <= mem[rd_addr];
    end
endmodule
__MATMUL_SEQUENTIAL_FILE_017__

# ----- rtl/matrix_uart.sv -----
cat > rtl/matrix_uart.sv <<'__MATMUL_SEQUENTIAL_FILE_018__'
`timescale 1ns/1ps
module matrix_uart (
    input wire clk, reset_n, enable,
    input wire [7:0] rx_data,
    input wire rx_valid,
    output wire [7:0] tx_data,
    output wire tx_valid,
    input wire tx_ready
);
    wire load_valid, load_matrix, load_ready;
    wire [5:0] load_addr;
    wire signed [15:0] load_data;
    wire [3:0] rows_m, inner_k, cols_n;
    wire core_reset, core_start, core_start_ready, core_done;
    wire core_result_valid, core_result_ready;
    wire [5:0] core_result_addr;
    wire signed [34:0] core_result_data;
    wire c_wr_en, c_rd_en;
    wire [5:0] c_rd_addr;
    wire signed [34:0] result_value;
    wire bcd_start, bcd_step, bcd_shift, result_negative;
    wire [43:0] bcd;

    matrix_controller u_control (
        .clk(clk), .reset_n(reset_n), .enable(enable),
        .rx_data(rx_data), .rx_valid(rx_valid),
        .tx_data(tx_data), .tx_valid(tx_valid), .tx_ready(tx_ready),
        .load_valid(load_valid), .load_matrix(load_matrix),
        .load_addr(load_addr), .load_data(load_data), .load_ready(load_ready),
        .rows_m(rows_m), .inner_k(inner_k), .cols_n(cols_n),
        .core_reset(core_reset), .core_start(core_start),
        .core_start_ready(core_start_ready), .core_done(core_done),
        .core_result_valid(core_result_valid), .core_result_ready(core_result_ready),
        .core_result_addr(core_result_addr), .c_wr_en(c_wr_en),
        .c_rd_en(c_rd_en), .c_rd_addr(c_rd_addr), .result_value(result_value),
        .bcd_start(bcd_start), .bcd_step(bcd_step), .bcd_shift(bcd_shift),
        .result_negative(result_negative), .bcd_digit(bcd[43:40])
    );

    matmul_sequential u_engine (
        .clk(clk), .rst(core_reset),
        .load_valid(load_valid), .load_matrix(load_matrix), .load_addr(load_addr),
        .load_data(load_data), .load_ready(load_ready),
        .start(core_start), .rows_m(rows_m), .inner_k(inner_k), .cols_n(cols_n),
        .start_ready(core_start_ready), .busy(), .done(core_done),
        .result_valid(core_result_valid), .result_ready(core_result_ready),
        .result_addr(core_result_addr), .result_data(core_result_data)
    );

    matrix_result_ram u_ram_c (
        .clk(clk), .wr_en(c_wr_en), .wr_addr(core_result_addr), .wr_data(core_result_data),
        .rd_en(c_rd_en), .rd_addr(c_rd_addr), .rd_data(result_value)
    );

    binary_to_bcd u_bcd (
        .clk(clk), .reset_n(reset_n), .start(bcd_start), .step(bcd_step),
        .shift_digit(bcd_shift), .value(result_value), .negative(result_negative), .bcd(bcd)
    );
endmodule
__MATMUL_SEQUENTIAL_FILE_018__

# ----- rtl/sevenseg_scan.sv -----
cat > rtl/sevenseg_scan.sv <<'__MATMUL_SEQUENTIAL_FILE_019__'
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
__MATMUL_SEQUENTIAL_FILE_019__

# ----- rtl/uart/uart_controller.sv -----
cat > rtl/uart/uart_controller.sv <<'__MATMUL_SEQUENTIAL_FILE_020__'
`timescale 1ns/1ps
module uart_controller (
    input  wire       clk_50mhz, reset_sync, uart_rx,
    input  wire       mode_rx, mode_matrix,
    input  wire [1:0] mode, requested_mode,
    input  wire [7:0] matrix_tx_data,
    input  wire       matrix_tx_valid,
    output wire       matrix_tx_ready, tx_busy, uart_tx, rx_valid,
    output wire [7:0] rx_data
);
    localparam [1:0] MODE_TX = 2'd1, MODE_MATRIX = 2'd3;
    assign matrix_tx_ready = mode_matrix && requested_mode == MODE_MATRIX && !tx_busy;

    uart_tx u_tx (
        .clk(clk_50mhz),
        .reset_n(reset_sync),
        .enable((mode == MODE_TX && requested_mode == MODE_TX) ||
                (mode_matrix && requested_mode == MODE_MATRIX && matrix_tx_valid)),
        .data(mode_matrix ? matrix_tx_data : 8'h41),
        .tx(uart_tx),
        .busy(tx_busy)
    );

    uart_rx u_rx (
        .clk(clk_50mhz),
        .reset_n(reset_sync),
        .rx_enable(mode_rx || mode_matrix),
        .rx(uart_rx),
        .data(rx_data),
        .valid(rx_valid)
    );
endmodule
__MATMUL_SEQUENTIAL_FILE_020__

# ----- rtl/uart_rx.sv -----
cat > rtl/uart_rx.sv <<'__MATMUL_SEQUENTIAL_FILE_021__'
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
__MATMUL_SEQUENTIAL_FILE_021__

# ----- rtl/uart_tx.sv -----
cat > rtl/uart_tx.sv <<'__MATMUL_SEQUENTIAL_FILE_022__'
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
__MATMUL_SEQUENTIAL_FILE_022__

# ----- tb/run.sh -----
cat > tb/run.sh <<'__MATMUL_SEQUENTIAL_FILE_023__'
#!/usr/bin/env bash
# Functional simulation. Quartus synthesis/fitting is a separate step.
set -euo pipefail

if (( $# > 1 )); then
    printf 'Usage: bash tb/run.sh [quick|full|core|protocol|uart]\n' >&2
    exit 2
fi

mode="${1:-quick}"
case "$mode" in
    quick) suites=(core protocol) ;;
    full) suites=(core protocol uart) ;;
    core|protocol|uart) suites=("$mode") ;;
    *) printf 'Unknown test suite: %s\n' "$mode" >&2; exit 2 ;;
esac

project_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd -- "$project_dir"
simulator="${SIM:-auto}"
verilator_bin="${VERILATOR:-verilator}"
if [[ -z "${VERILATOR:-}" ]] && ! command -v verilator >/dev/null 2>&1; then
    if command -v verilator-cli >/dev/null 2>&1; then
        verilator_bin=verilator-cli
    fi
fi

if [[ "$simulator" == auto ]]; then
    if command -v "$verilator_bin" >/dev/null 2>&1; then
        simulator=verilator
    elif command -v iverilog >/dev/null 2>&1 && command -v vvp >/dev/null 2>&1; then
        simulator=iverilog
    else
        printf 'Install Verilator with a C++ compiler and make, or Icarus Verilog.\n' >&2
        exit 1
    fi
fi
case "$simulator" in
    verilator)
        command -v "$verilator_bin" >/dev/null
        if [[ "$project_dir" == *[[:space:]]* ]]; then
            printf 'Verilator/GNU Make requires a project path without spaces.\n' >&2
            printf 'Create the project at a path such as ./matmul_sequential.\n' >&2
            exit 1
        fi
        ;;
    iverilog) command -v iverilog >/dev/null; command -v vvp >/dev/null ;;
    *) printf 'SIM must be auto, verilator, or iverilog.\n' >&2; exit 2 ;;
esac

mkdir -p build/verification
for suite in "${suites[@]}"; do
    case "$suite" in
        core) top=tb_matmul_sequential; success='ALL SEQUENTIAL CORE TESTS PASS' ;;
        protocol) top=tb_matrix_uart; success='ALL MATRIX UART TESTS PASS' ;;
        uart) top=tb_board_uart; success='ALL BOARD UART TESTS PASS' ;;
    esac
    compile_log="build/verification/${suite}_compile.log"
    run_log="build/verification/${suite}_run.log"
    printf '\nRunning %s with %s...\n' "$suite" "$simulator"
    if [[ "$simulator" == verilator ]]; then
        build_dir="build/verilator/$suite"
        mkdir -p "$build_dir"
        if ! "$verilator_bin" --binary --timing --assert -Wno-fatal \
                --top-module "$top" --Mdir "$build_dir" -j "${JOBS:-2}" \
                -f rtl/files.f "tb/$top.sv" >"$compile_log" 2>&1; then
            cat "$compile_log" >&2
            exit 1
        fi
        "$build_dir/V$top" | tee "$run_log"
    else
        mkdir -p build/iverilog
        executable="build/iverilog/$top.vvp"
        if ! iverilog -g2012 -Wall -s "$top" -o "$executable" \
                -f rtl/files.f "tb/$top.sv" >"$compile_log" 2>&1; then
            cat "$compile_log" >&2
            exit 1
        fi
        vvp -N "$executable" | tee "$run_log"
    fi
    if ! grep -Fq "$success" "$run_log"; then
        printf 'Missing PASS completion marker for %s. See %s.\n' "$suite" "$run_log" >&2
        exit 1
    fi
done
printf '\nSelected simulations passed. Logs: build/verification/\n'
__MATMUL_SEQUENTIAL_FILE_023__

# ----- tb/tb_board_uart.sv -----
cat > tb/tb_board_uart.sv <<'__MATMUL_SEQUENTIAL_FILE_024__'
`timescale 1ns/1ps

// Public-pin integration check. Uses the real 50 MHz board clock, the real
// 20 ms DIP debounce, and UART frames of 5208 system clocks per bit.
module tb_board_uart;
    localparam integer BIT_CYCLES = 5208;

    reg clk_50mhz = 1'b0;
    always #10 clk_50mhz = ~clk_50mhz;

    reg reset_n = 1'b0;
    reg dip1_n = 1'b1;
    reg dip2_n = 1'b1;
    reg dip3_n = 1'b1;
    reg uart_rx = 1'b1;
    wire uart_tx;
    wire [3:0] led_n, digit_n;
    wire [7:0] seg_n;

    matmul dut (
        .clk_50mhz(clk_50mhz), .reset_n(reset_n),
        .dip1_n(dip1_n), .dip2_n(dip2_n), .dip3_n(dip3_n),
        .uart_rx(uart_rx), .uart_tx(uart_tx),
        .led_n(led_n), .digit_n(digit_n), .seg_n(seg_n)
    );

    string expected_reply = "";
    integer reply_index = 0;
    integer decoded_bytes = 0;
    bit checking_reply = 1'b0;
    reg [7:0] received_byte;

    // Decoder is independent of the DUT UART state and divider registers.
    // Detect the serial start edge, then sample each bit at its midpoint.
    task automatic receive_uart_byte(output reg [7:0] value);
        integer b;
        begin
            @(negedge uart_tx);
            repeat (BIT_CYCLES / 2) @(posedge clk_50mhz);
            #1;
            if (uart_tx !== 1'b0)
                $fatal(1, "UART TX start bit was not low at its midpoint");
            for (b = 0; b < 8; b = b + 1) begin
                repeat (BIT_CYCLES) @(posedge clk_50mhz);
                #1;
                value[b] = uart_tx;
            end
            repeat (BIT_CYCLES) @(posedge clk_50mhz);
            #1;
            if (uart_tx !== 1'b1)
                $fatal(1, "UART TX stop bit was not high at its midpoint");
        end
    endtask

    initial begin : tx_monitor
        forever begin
            receive_uart_byte(received_byte);
            if (!checking_reply)
                $fatal(1, "Unexpected UART TX byte 0x%02x", received_byte);
            if (reply_index >= expected_reply.len())
                $fatal(1, "UART TX reply has unexpected extra bytes");
            if (received_byte !== expected_reply[reply_index])
                $fatal(1, "UART TX mismatch at byte %0d: got 0x%02x expected 0x%02x",
                       reply_index, received_byte, expected_reply[reply_index]);
            reply_index = reply_index + 1;
            decoded_bytes = decoded_bytes + 1;
            if (reply_index == expected_reply.len())
                checking_reply = 1'b0;
        end
    end

    task automatic expect_reply(input string text);
        begin
            if (checking_reply)
                $fatal(1, "Previous UART TX reply has not finished");
            expected_reply = text;
            reply_index = 0;
            checking_reply = 1'b1;
        end
    endtask

    task automatic send_uart_byte(input reg [7:0] value);
        integer b;
        begin
            @(negedge clk_50mhz);
            uart_rx = 1'b0;
            repeat (BIT_CYCLES) @(negedge clk_50mhz);
            for (b = 0; b < 8; b = b + 1) begin
                uart_rx = value[b];
                repeat (BIT_CYCLES) @(negedge clk_50mhz);
            end
            uart_rx = 1'b1;
            repeat (BIT_CYCLES) @(negedge clk_50mhz);
        end
    endtask

    task automatic send_text(input string text);
        integer i;
        begin
            for (i = 0; i < text.len(); i = i + 1)
                send_uart_byte(text[i]);
        end
    endtask

    initial begin : stimulus
        repeat (8) @(negedge clk_50mhz);
        reset_n = 1'b1;
        repeat (8) @(negedge clk_50mhz);
        if (led_n !== 4'b1111 || digit_n !== 4'b1111 || seg_n !== 8'hff)
            $fatal(1, "Board outputs are not idle after reset release");

        expect_reply($sformatf("READY%c%c", 13, 10));
        dip3_n = 1'b0;
        wait (led_n === 4'b1011);
        wait (!checking_reply);
        $display("PASS board: DIP3 debounce/mode and physical UART READY (7 bytes)");

        expect_reply($sformatf("C 2 2%c%c19 22%c%c43 50%c%cREADY%c%c",
                              13, 10, 13, 10, 13, 10, 13, 10));
        send_text($sformatf("M 2 2 2%c1 2%c3 4%c5 6%c7 8%c",
                           10, 10, 10, 10, 10));
        wait (!checking_reply);
        if (reply_index != 28)
            $fatal(1, "Wrong byte count for textbook matrix response");
        $display("PASS board: full bit-level RX/TX 2x2 multiplication: [19 22; 43 50]");

        @(negedge clk_50mhz);
        dip3_n = 1'b1;
        dip2_n = 1'b0;
        wait (led_n === 4'b1101);
        send_uart_byte(8'h37);
        repeat (1000) @(posedge clk_50mhz);
        #1;
        if (digit_n !== 4'b1110 || seg_n !== 8'hf8)
            $fatal(1, "DIP2 digit 7 mismatch: digit_n=%b seg_n=%02x", digit_n, seg_n);
        if (uart_tx !== 1'b1)
            $fatal(1, "UART TX is not idle in receive-only mode");
        $display("PASS board: DIP2 debounce/mode, physical RX '7', DIG1 segments f8");

        @(negedge clk_50mhz);
        reset_n = 1'b0;
        repeat (8) @(posedge clk_50mhz);
        #1;
        if (led_n !== 4'b1111 || digit_n !== 4'b1111 || seg_n !== 8'hff || uart_tx !== 1'b1)
            $fatal(1, "Reset did not restore board outputs to idle");
        if (decoded_bytes != 35)
            $fatal(1, "Expected 35 independently decoded UART TX bytes; got %0d", decoded_bytes);
        $display("PASS board: reset outputs; 35 decoded UART TX frames passed 8N1 checks");
        $display("ALL BOARD UART TESTS PASS");
        $finish;
    end

    initial begin
        #300000000;
        $fatal(1, "Board UART test timeout after 300 ms");
    end
endmodule
__MATMUL_SEQUENTIAL_FILE_024__

# ----- tb/tb_matmul_sequential.sv -----
cat > tb/tb_matmul_sequential.sv <<'__MATMUL_SEQUENTIAL_FILE_025__'
`timescale 1ns/1ps
`default_nettype none

// Independent golden model: ordinary row/column/k loops, using signed 64-bit
// arithmetic. The DUT is checked only through its scalar-load/result interface.
module tb_matmul_sequential;
    reg clk = 1'b0;
    always #10 clk = ~clk;

    reg rst = 1'b1;
    reg load_valid = 1'b0;
    reg load_matrix = 1'b0;
    reg [5:0] load_addr = 6'd0;
    reg signed [15:0] load_data = 16'sd0;
    wire load_ready;
    reg start = 1'b0;
    reg [3:0] rows_m = 4'd1, inner_k = 4'd1, cols_n = 4'd1;
    wire start_ready, busy, done, result_valid;
    reg result_ready = 1'b1;
    wire [5:0] result_addr;
    wire signed [34:0] result_data;

    matmul_sequential #(.ELEM_W(16), .ACC_W(35)) dut (
        .clk(clk), .rst(rst),
        .load_valid(load_valid), .load_matrix(load_matrix),
        .load_addr(load_addr), .load_data(load_data), .load_ready(load_ready),
        .start(start), .rows_m(rows_m), .inner_k(inner_k), .cols_n(cols_n),
        .start_ready(start_ready), .busy(busy), .done(done),
        .result_valid(result_valid), .result_ready(result_ready),
        .result_addr(result_addr), .result_data(result_data)
    );

    reg signed [15:0] a [0:63];
    reg signed [15:0] b [0:63];
    longint signed expected [0:63];
    reg [31:0] random_state = 32'h73a951ec;
    integer m, k_dim, n;
    integer clock_count = 0;
    integer start_cycle, done_cycle, received, pass_count = 0;
    integer expected_addr;
    bit checking = 0, completed = 0, check_latency = 0;
    bit was_stalled = 0, done_previous = 0;
    reg [5:0] held_addr;
    reg signed [34:0] held_data;
    string case_name;

    function automatic [31:0] next_random;
        begin
            random_state = {random_state[30:0],
                random_state[31] ^ random_state[21] ^ random_state[1] ^ random_state[0]};
            next_random = random_state;
        end
    endfunction

    // Handshakes are sampled before nonblocking updates. done is sampled after
    // the same edge's updates, so start-to-done counts accepted hardware clocks.
    always @(posedge clk) begin
        clock_count = clock_count + 1;
        if (!rst) begin
            if (busy && (load_ready || start_ready))
                $fatal(1, "Input accepted while busy");
            if (checking) begin
                if (start && start_ready) begin
                    if (start_cycle >= 0)
                        $fatal(1, "%s: duplicate accepted start", case_name);
                    start_cycle = clock_count;
                end
                if (was_stalled &&
                    (!result_valid || result_addr !== held_addr || result_data !== held_data))
                    $fatal(1, "%s: result changed before stalled transfer was accepted", case_name);
                was_stalled = result_valid && !result_ready;
                if (was_stalled) begin
                    held_addr = result_addr;
                    held_data = result_data;
                end
                if (result_valid && result_ready) begin
                    if (start_cycle < 0 || received >= m*n)
                        $fatal(1, "%s: unexpected result", case_name);
                    expected_addr = (received / n)*8 + received % n;
                    if (result_addr !== expected_addr[5:0])
                        $fatal(1, "%s: result %0d address %0d, expected %0d",
                            case_name, received, result_addr, expected_addr);
                    if ($signed(result_data) !== expected[expected_addr])
                        $fatal(1, "%s: C[%0d] = %0d, expected %0d",
                            case_name, expected_addr, $signed(result_data), expected[expected_addr]);
                    received = received + 1;
                end
            end else begin
                was_stalled = 0;
            end
        end else begin
            was_stalled = 0;
        end

        #1ps;
        if (!rst && done && done_previous)
            $fatal(1, "done lasted more than one clock");
        done_previous = !rst && done;
        if (checking && !rst && done) begin
            if (completed || received != m*n || busy || result_valid)
                $fatal(1, "%s: done without exactly %0d accepted results", case_name, m*n);
            done_cycle = clock_count;
            if (check_latency && done_cycle-start_cycle != m*n*(3*k_dim+1))
                $fatal(1, "%s: latency %0d, expected %0d clocks",
                    case_name, done_cycle-start_cycle, m*n*(3*k_dim+1));
            completed = 1;
        end
    end

    task automatic calculate_expected;
        integer r, c, kk;
        longint signed av, bv;
        begin
            for (r=0; r<64; r=r+1) expected[r] = 0;
            for (r=0; r<m; r=r+1)
                for (c=0; c<n; c=c+1)
                    for (kk=0; kk<k_dim; kk=kk+1) begin
                        av = a[8*r+kk];
                        bv = b[8*kk+c];
                        expected[8*r+c] = expected[8*r+c] + av*bv;
                    end
        end
    endtask

    task automatic prepare_case(input integer mm, kk, nn, pattern);
        integer r, c;
        reg [31:0] random_word;
        begin
            m = mm; k_dim = kk; n = nn;
            for (r=0; r<64; r=r+1) begin a[r]=0; b[r]=0; end
            for (r=0; r<m; r=r+1)
                for (c=0; c<k_dim; c=c+1) begin
                    case (pattern)
                        2, 3: a[8*r+c] = -16'sd32768;
                        4: a[8*r+c] = 0;
                        5: a[8*r+c] = (r==c) ? 16'sd1 : 16'sd0;
                        6: begin random_word=next_random(); a[8*r+c]=random_word[15:0]; end
                        7: a[8*r+c] = 16'sd32767;
                        default: a[8*r+c] = (7*r+3*c)%19-9;
                    endcase
                end
            for (r=0; r<k_dim; r=r+1)
                for (c=0; c<n; c=c+1) begin
                    case (pattern)
                        2: b[8*r+c] = -16'sd32768;
                        3, 7: b[8*r+c] = 16'sd32767;
                        4: b[8*r+c] = 0;
                        6: begin random_word=next_random(); b[8*r+c]=random_word[15:0]; end
                        default: b[8*r+c] = (5*r+11*c)%23-11;
                    endcase
                end
            if (pattern==0) begin
                a[0]=1; a[1]=2; a[8]=3; a[9]=4;
                b[0]=5; b[1]=6; b[8]=7; b[9]=8;
            end
            calculate_expected();
        end
    endtask

    task automatic load_inputs;
        integer which, r, c, nr, nc;
        begin
            @(negedge clk);
            rows_m=m; inner_k=k_dim; cols_n=n;
            start=0; load_valid=0;
            for (which=0; which<2; which=which+1) begin
                nr = which ? k_dim : m;
                nc = which ? n : k_dim;
                for (r=0; r<nr; r=r+1)
                    for (c=0; c<nc; c=c+1) begin
                        @(negedge clk);
                        if (!load_ready) $fatal(1, "Load interface unexpectedly blocked");
                        load_valid=1; load_matrix=(which!=0);
                        load_addr=8*r+c;
                        load_data=which ? b[8*r+c] : a[8*r+c];
                    end
            end
            @(negedge clk);
            load_valid=0;
        end
    endtask

    task automatic execute_loaded(input string label_text, input bit stalls);
        integer first_holds, last_holds, waited;
        begin
            @(negedge clk);
            case_name=label_text; received=0; completed=0;
            start_cycle=-1; done_cycle=-1; was_stalled=0;
            check_latency=!stalls; checking=1;
            first_holds=0; last_holds=0; waited=0;
            result_ready=!stalls;
            if (!start_ready) $fatal(1, "%s: start not ready", label_text);
            start=1;
            @(negedge clk);
            start=0;
            while (!completed) begin
                if (stalls) begin
                    if (result_valid && received==0 && first_holds<4) begin
                        result_ready=0; first_holds=first_holds+1;
                    end else if (result_valid && received==m*n-1 && last_holds<6) begin
                        result_ready=0; last_holds=last_holds+1;
                    end else begin
                        result_ready=(waited%7 != 0 && waited%7 != 1 && waited%7 != 2);
                    end
                end
                waited=waited+1;
                if (waited>20000) $fatal(1, "%s: completion timeout", label_text);
                @(negedge clk);
            end
            checking=0; result_ready=1;
            pass_count=pass_count+1;
            $display("PASS %s: %0dx%0d * %0dx%0d, %0d results, %0d clocks%s",
                label_text, m, k_dim, k_dim, n, received, done_cycle-start_cycle,
                stalls ? " (includes result stalls)" : "");
        end
    endtask

    task automatic run_case(input string label_text, input integer mm, kk, nn, pattern, input bit stalls);
        begin
            prepare_case(mm,kk,nn,pattern);
            load_inputs();
            execute_loaded(label_text,stalls);
        end
    endtask

    task automatic reject_dimensions(input integer mm, kk, nn);
        integer i;
        begin
            @(negedge clk);
            rows_m=mm; inner_k=kk; cols_n=nn; start=1; load_valid=0;
            for (i=0; i<3; i=i+1) begin
                @(posedge clk); #1ps;
                if (start_ready || busy || result_valid || done)
                    $fatal(1, "Invalid dimensions %0d,%0d,%0d accepted", mm,kk,nn);
            end
            @(negedge clk); start=0;
        end
    endtask

    task automatic test_load_priority;
        begin
            prepare_case(2,2,2,0); load_inputs();
            @(negedge clk);
            load_valid=1; load_matrix=0; load_addr=0; load_data=-16'sd11; start=1;
            #1ps;
            if (!load_ready || start_ready) $fatal(1, "Load/start priority guard failed");
            @(posedge clk); #1ps;
            if (busy || result_valid || done) $fatal(1, "Start won over simultaneous load");
            @(negedge clk); load_valid=0; start=0;
            a[0]=-16'sd11; calculate_expected();
            execute_loaded("simultaneous_load_has_priority",0);
        end
    endtask

    task automatic abort_with_reset(input bit at_output);
        integer waited;
        reg [5:0] saved_addr;
        reg signed [34:0] saved_data;
        begin
            prepare_case(3,5,4,6); load_inputs();
            @(negedge clk); result_ready=0; start=1;
            @(negedge clk); start=0;
            if (at_output) begin
                waited=0;
                while (!result_valid) begin
                    @(negedge clk); waited=waited+1;
                    if (waited>200) $fatal(1, "No output before reset/stall check");
                end
                saved_addr=result_addr; saved_data=result_data;
                repeat (4) begin
                    @(negedge clk);
                    if (!result_valid || result_addr!==saved_addr || result_data!==saved_data)
                        $fatal(1, "Stalled output changed before reset");
                end
            end else begin
                repeat (5) @(negedge clk);
                if (!busy || result_valid) $fatal(1, "Reset did not target the compute phase");
                // A write and start while busy must both be refused.
                load_valid=1; start=1; load_data=16'sd1234; load_addr=0;
                #1ps;
                if (load_ready || start_ready) $fatal(1, "Busy core accepted input");
                @(negedge clk); load_valid=0; start=0;
            end
            rst=1;
            @(posedge clk); #1ps;
            if (busy || result_valid || done) $fatal(1, "Reset did not abort work");
            @(negedge clk); rst=0; result_ready=1;
            repeat (3) begin
                @(negedge clk);
                if (busy || result_valid || done) $fatal(1, "Aborted work reappeared after reset");
            end
            $display("PASS reset abort during %s", at_output ? "stalled result" : "computation");
        end
    endtask

    integer test_index;
    initial begin
        repeat (4) @(negedge clk);
        rst=0;
        reject_dimensions(0,1,1); reject_dimensions(1,0,1); reject_dimensions(1,1,0);
        reject_dimensions(9,1,1); reject_dimensions(1,9,1); reject_dimensions(1,1,9);
        $display("PASS invalid dimensions: zero or nine in every dimension is rejected");
        run_case("textbook_2x2",2,2,2,0,0);
        run_case("rectangular_3x5_by_5x7",3,5,7,1,0);
        run_case("single_negative_extreme",1,1,1,3,0);
        run_case("single_positive_extreme",1,1,1,7,0);
        run_case("max_positive_sum_8589934592",8,8,8,2,0);
        run_case("negative_extreme_with_stalls",8,8,8,3,1);
        run_case("zero_matrix_with_stalls",8,8,8,4,1);
        run_case("left_identity",8,8,8,5,0);
        run_case("smaller_job_without_reset",1,3,2,1,0);
        for (test_index=0; test_index<10; test_index=test_index+1)
            run_case($sformatf("random_%0d",test_index),
                (test_index*3)%8+1,(test_index*5+2)%8+1,(test_index*7+1)%8+1,
                6,test_index%2);
        test_load_priority();
        abort_with_reset(0);
        run_case("recovery_after_compute_reset",3,3,2,1,0);
        abort_with_reset(1);
        run_case("recovery_after_output_reset",1,1,1,3,0);
        $display("ALL SEQUENTIAL CORE TESTS PASS: %0d completed matrix jobs plus invalid-start/reset checks",pass_count);
        $finish;
    end

    initial begin
        #4000000;
        $fatal(1, "Global testbench timeout");
    end
endmodule

`default_nettype wire
__MATMUL_SEQUENTIAL_FILE_025__

# ----- tb/tb_matrix_uart.sv -----
cat > tb/tb_matrix_uart.sv <<'__MATMUL_SEQUENTIAL_FILE_026__'
`timescale 1ns/1ps
`default_nettype none

// Byte-interface integration regression. UART bit timing is tested separately;
// this bench exercises the public matrix_uart protocol and numeric results.
module tb_matrix_uart;
    reg clk = 1'b0;
    always #10 clk = ~clk;

    reg reset_n = 1'b0;
    reg enable = 1'b1;
    reg [7:0] rx_data = 8'd0;
    reg rx_valid = 1'b0;
    wire [7:0] tx_data;
    wire tx_valid;
    reg allow_tx = 1'b1;
    reg stalls_enabled = 1'b0;
    integer cycles = 0;
    wire tx_ready = allow_tx && (!stalls_enabled || ((cycles % 7) < 3));

    matrix_uart dut (
        .clk(clk), .reset_n(reset_n), .enable(enable),
        .rx_data(rx_data), .rx_valid(rx_valid),
        .tx_data(tx_data), .tx_valid(tx_valid), .tx_ready(tx_ready)
    );

    reg signed [15:0] a [0:7][0:7];
    reg signed [15:0] b [0:7][0:7];
    string expected;
    string current_case;
    string crlf;
    string ready_message;
    string error_message;
    integer received_count = 0;
    integer cases_passed = 0;
    reg checking = 1'b0;
    reg was_stalled = 1'b0;
    reg [7:0] stalled_data;

    always @(negedge clk)
        cycles = cycles + 1;

    // Observe the pre-NBA transfer, exactly as a UART transmitter would.
    always @(posedge clk) begin
        if (!reset_n || !enable) begin
            was_stalled = 1'b0;
        end else begin
            if (was_stalled && (!tx_valid || tx_data !== stalled_data))
                $fatal(1, "TX payload changed during backpressure in %s", current_case);
            was_stalled = tx_valid && !tx_ready;
            stalled_data = tx_data;
            if (checking && tx_valid && tx_ready) begin
                if (received_count >= expected.len())
                    $fatal(1, "Unexpected extra TX byte 0x%02x in %s", tx_data, current_case);
                if (tx_data !== expected[received_count])
                    $fatal(1, "Reply mismatch in %s at byte %0d: got 0x%02x expected 0x%02x",
                           current_case, received_count, tx_data, expected[received_count]);
                received_count = received_count + 1;
            end
        end
    end

    task automatic arm_reply(input string label, input string reply);
        begin
            @(negedge clk);
            current_case = label;
            expected = reply;
            received_count = 0;
            checking = 1'b1;
        end
    endtask

    task automatic wait_reply;
        integer waited;
        begin
            waited = 0;
            while (received_count != expected.len() && waited < 100000) begin
                @(negedge clk);
                waited = waited + 1;
            end
            if (received_count != expected.len())
                $fatal(1, "Reply timeout in %s: received %0d/%0d bytes",
                       current_case, received_count, expected.len());
            // Keep the scoreboard armed to detect an extra byte after READY.
            repeat (3) @(negedge clk);
            cases_passed = cases_passed + 1;
            $display("PASS protocol: %s (%0d bytes)", current_case, received_count);
        end
    endtask

    task automatic send_byte(input reg [7:0] value);
        begin
            @(negedge clk);
            rx_data = value;
            rx_valid = 1'b1;
            @(negedge clk);
            rx_valid = 1'b0;
        end
    endtask

    task automatic send_text(input string value);
        integer index;
        begin
            for (index = 0; index < value.len(); index = index + 1)
                send_byte(value[index]);
        end
    endtask

    task automatic fill_pattern;
        integer r, c;
        begin
            for (r = 0; r < 8; r = r + 1)
                for (c = 0; c < 8; c = c + 1) begin
                    a[r][c] = ((5*r + 3*c) % 17) - 8;
                    b[r][c] = ((7*r + 2*c) % 19) - 9;
                end
        end
    endtask

    function automatic string matrix_reply(input integer m, inner, n);
        integer r, c, k;
        longint signed sum, av, bv;
        string reply;
        begin
            reply = {$sformatf("C %0d %0d", m, n), crlf};
            for (r = 0; r < m; r = r + 1) begin
                for (c = 0; c < n; c = c + 1) begin
                    sum = 0;
                    for (k = 0; k < inner; k = k + 1) begin
                        av = $signed(a[r][k]);
                        bv = $signed(b[k][c]);
                        sum = sum + av*bv;
                    end
                    reply = {reply, $sformatf("%0d", sum)};
                    if (c != n-1)
                        reply = {reply, " "};
                end
                reply = {reply, crlf};
            end
            matrix_reply = {reply, ready_message};
        end
    endfunction

    task automatic send_matrices(input integer m, inner, n);
        integer r, c;
        begin
            send_text($sformatf("M %0d %0d %0d ", m, inner, n));
            for (r = 0; r < m; r = r + 1)
                for (c = 0; c < inner; c = c + 1)
                    send_text($sformatf("%0d ", $signed(a[r][c])));
            for (r = 0; r < inner; r = r + 1)
                for (c = 0; c < n; c = c + 1)
                    send_text($sformatf("%0d ", $signed(b[r][c])));
        end
    endtask

    task automatic run_matrix(input string label, input integer m, inner, n);
        begin
            arm_reply(label, matrix_reply(m, inner, n));
            send_matrices(m, inner, n);
            wait_reply();
        end
    endtask

    task automatic reject_request(input string label, input string request);
        begin
            arm_reply(label, error_message);
            send_text(request);
            wait_reply();
        end
    endtask

    task automatic reset_and_ready(input string label);
        begin
            @(negedge clk);
            checking = 1'b0;
            reset_n = 1'b0;
            rx_valid = 1'b0;
            repeat (3) @(negedge clk);
            allow_tx = 1'b1;
            stalls_enabled = 1'b0;
            arm_reply(label, ready_message);
            reset_n = 1'b1;
            wait_reply();
        end
    endtask

    task automatic disable_and_ready(input string label);
        begin
            @(negedge clk);
            checking = 1'b0;
            enable = 1'b0;
            rx_valid = 1'b0;
            repeat (3) @(negedge clk);
            allow_tx = 1'b1;
            stalls_enabled = 1'b0;
            arm_reply(label, ready_message);
            enable = 1'b1;
            wait_reply();
        end
    endtask

    // Reach an actual result-transmit phase; accept one header byte, then stall.
    task automatic begin_partial_output;
        integer waited;
        begin
            @(negedge clk);
            checking = 1'b0;
            allow_tx = 1'b0;
            send_matrices(2, 2, 2);
            waited = 0;
            while (!tx_valid && waited < 1000) begin
                @(negedge clk);
                waited = waited + 1;
            end
            if (!tx_valid)
                $fatal(1, "Failed to reach output phase for abort test");
            allow_tx = 1'b1;
            @(posedge clk);
            @(negedge clk);
            allow_tx = 1'b0;
            repeat (2) @(negedge clk);
        end
    endtask

    integer r, c;
    initial begin
        // Construct CR/LF as bytes, avoiding simulator-specific string escapes.
        crlf = {8'h0d, 8'h0a};
        ready_message = {"READY", crlf};
        error_message = {"ERR", crlf, "READY", crlf};
        fill_pattern();
        reset_and_ready("initial READY");

        a[0][0] = 1; a[0][1] = 2; a[1][0] = 3; a[1][1] = 4;
        b[0][0] = 5; b[0][1] = 6; b[1][0] = 7; b[1][1] = 8;
        run_matrix("textbook 2x2 -> 19 22 / 43 50", 2, 2, 2);
        a[0][0] = -12; b[0][0] = 7;
        run_matrix("negative 1x1", 1, 1, 1);
        a[0][0] = -32768; b[0][0] = 0;
        run_matrix("zero result after negative job", 1, 1, 1);
        fill_pattern();
        run_matrix("rectangular 3x5 by 5x2", 3, 5, 2);
        for (r = 0; r < 8; r = r + 1)
            for (c = 0; c < 8; c = c + 1) begin
                a[r][c] = -32768;
                b[r][c] = -32768;
            end
        run_matrix("signed35 positive extreme 8589934592", 8, 8, 8);
        for (r = 0; r < 8; r = r + 1)
            for (c = 0; c < 8; c = c + 1)
                b[r][c] = 32767;
        run_matrix("signed35 negative extreme -8589672448", 8, 8, 8);
        fill_pattern();
        run_matrix("small matrix after 8x8 without reset", 2, 3, 1);

        reject_request("dimension zero", "M 0 ");
        reject_request("dimension greater than eight", "M 9 ");
        reject_request("negative dimension", "M -1 ");
        reject_request("zero inner dimension", "M 1 0 ");
        reject_request("invalid column dimension", "M 1 1 9 ");
        reject_request("sign-only token", "M 1 1 1 + ");
        reject_request("invalid element character", "M 1 1 1 x");
        reject_request("positive signed16 overflow", "M 1 1 1 32768 ");
        reject_request("negative signed16 overflow", "M 1 1 1 -32769 ");

        a[0][0] = -3; b[0][0] = 7;
        arm_reply("lowercase m restarts a partial A matrix", matrix_reply(1, 1, 1));
        send_text("M 2 2 2 123 ");
        send_text("m 1 1 1 -3 7 ");
        wait_reply();
        a[0][0] = 4; b[0][0] = 5;
        arm_reply("M restarts while receiving dimensions", matrix_reply(1, 1, 1));
        send_text("M 2 M 1 1 1 +4 +5 ");
        wait_reply();

        // Delimiters are required; no computation until the final delimiter.
        a[0][0] = 6; b[0][0] = 7;
        arm_reply("last B token needs a delimiter", matrix_reply(1, 1, 1));
        send_text("M 1 1 1 6 7");
        repeat (100) @(negedge clk);
        if (received_count != 0)
            $fatal(1, "A reply started before the last B delimiter");
        send_byte(8'h09);
        wait_reply();

        fill_pattern();
        arm_reply("TX stalls and RX ignored during computation", matrix_reply(8, 8, 8));
        allow_tx = 1'b0;
        send_matrices(8, 8, 8);
        // Arrives after request completion, well within the 1600-clock job.
        send_text("M 1 1 1 99 99 ");
        repeat (1800) @(negedge clk);
        if (!tx_valid || received_count != 0)
            $fatal(1, "Expected a stalled result header with no accepted bytes");
        repeat (12) @(negedge clk);
        stalls_enabled = 1'b1;
        allow_tx = 1'b1;
        wait_reply();
        stalls_enabled = 1'b0;
        run_matrix("next job after stalled output", 1, 1, 1);

        @(negedge clk);
        checking = 1'b0;
        allow_tx = 1'b0;
        send_matrices(8, 8, 8);
        repeat (30) @(negedge clk);
        reset_and_ready("reset aborts computation and emits READY");
        run_matrix("recovery after compute reset", 2, 3, 2);

        @(negedge clk);
        checking = 1'b0;
        allow_tx = 1'b0;
        send_matrices(8, 8, 8);
        repeat (30) @(negedge clk);
        disable_and_ready("mode disable aborts computation");
        run_matrix("recovery after compute disable", 1, 2, 1);

        begin_partial_output();
        reset_and_ready("reset aborts partial output");
        run_matrix("recovery after output reset", 1, 1, 1);
        begin_partial_output();
        disable_and_ready("mode disable aborts partial output");
        run_matrix("recovery after output disable", 2, 1, 2);

        repeat (20) @(negedge clk);
        $display("ALL MATRIX UART TESTS PASS: %0d protocol cases", cases_passed);
        $finish;
    end

    initial begin
        #100000000;
        $fatal(1, "Global protocol test timeout");
    end
endmodule

`default_nettype wire
__MATMUL_SEQUENTIAL_FILE_026__

# ----- verification/RESULTS.md -----
cat > verification/RESULTS.md <<'__MATMUL_SEQUENTIAL_FILE_027__'
# Verification record

Source delivery: `create_matmul_sequential.sh`, 2026-12-12.

## Executed checks

| Layer | Actual result | Testbench / evidence |
| --- | --- | --- |
| Sequential engine | PASS: 22 completed matrix jobs, plus invalid dimensions, load/start priority, and reset abort/recovery | `tb/tb_matmul_sequential.sv`, `core.log` |
| ASCII matrix protocol | PASS: 30 cases | `tb/tb_matrix_uart.sv`, `protocol.log` |
| Full board serial interface | PASS: 35 TX frames independently decoded; READY, 2x2 calculation, DIP2 digit 7, reset | `tb/tb_board_uart.sv`, `uart.log` |
| Python GUI | PASS: built-in `--self-test` | `matrix_gui.py` |

The three HDL benches were executed with Verilator 5.54 using `--binary --timing --assert -Wno-fatal`. All exited successfully. The logs beside this document record those runs; rerunning `bash tb/run.sh full` writes new logs to `build/verification/`.

Core cases include rectangular matrices, negative values, zero, identity, ten deterministic random jobs, repeated use without reset, signed35 extremes, output backpressure and reset during both compute and a stalled result. The reference calculation uses ordinary scalar multiplication and accumulation. The protocol bench checks complete replies through public ports, including rejection of malformed input, restarting input with M/m, output stalls, reset and mode changes. The full board bench drives and observes actual serial bits through top-level ports; it uses the 50 MHz clock, 5208 clocks/bit, and the original 20 ms switch debounce.

## Latency evidence

With no output stalls, accepted start to final result handshake/done:

| A × B dimensions | Measured engine clocks |
| --- | ---: |
| 2×2 × 2×2 | 28 |
| 3×5 × 5×7 | 336 |
| 8×8 × 8×8 | 1600 |

These agree with `m*n*(3*k+1)`. At a target 50 MHz, 1600 clocks correspond to 32 microseconds. This is a cycle-count calculation; it excludes loading matrices, UART transport and decimal formatting, and does not establish timing closure on hardware.

## Limits

Quartus is unavailable in the execution environment, so Analysis & Synthesis, Fitter, TimeQuest and board programming were not executed. Physical DSP/M9K use, logic usage, timing closure and SDC collection matches must be checked in the user's Quartus compile. One shared variable-by-variable multiplier is described in the matrix core RTL. Resource mapping remains a synthesis decision.

Verilator reports width-conversion warnings in index/dimension comparisons, the inherited parser/UART logic and testbench formatting; there were no compile or runtime errors. The optional Icarus branch of the runner has not been exercised here. No claim of post-fit or on-board verification is made.
__MATMUL_SEQUENTIAL_FILE_027__

# ----- verification/core.log -----
cat > verification/core.log <<'__MATMUL_SEQUENTIAL_FILE_028__'
PASS invalid dimensions: zero or nine in every dimension is rejected
PASS textbook_2x2: 2x2 * 2x2, 4 results, 28 clocks                         
PASS rectangular_3x5_by_5x7: 3x5 * 5x7, 21 results, 336 clocks                         
PASS single_negative_extreme: 1x1 * 1x1, 1 results, 4 clocks                         
PASS single_positive_extreme: 1x1 * 1x1, 1 results, 4 clocks                         
PASS max_positive_sum_8589934592: 8x8 * 8x8, 64 results, 1600 clocks                         
PASS negative_extreme_with_stalls: 8x8 * 8x8, 64 results, 1799 clocks (includes result stalls)
PASS zero_matrix_with_stalls: 8x8 * 8x8, 64 results, 1799 clocks (includes result stalls)
PASS left_identity: 8x8 * 8x8, 64 results, 1600 clocks                         
PASS smaller_job_without_reset: 1x3 * 3x2, 2 results, 20 clocks                         
PASS random_0: 1x3 * 3x2, 2 results, 20 clocks                         
PASS random_1: 4x8 * 8x1, 4 results, 119 clocks (includes result stalls)
PASS random_2: 7x5 * 5x8, 56 results, 896 clocks                         
PASS random_3: 2x2 * 2x7, 14 results, 109 clocks (includes result stalls)
PASS random_4: 5x7 * 7x6, 30 results, 660 clocks                         
PASS random_5: 8x4 * 4x5, 40 results, 571 clocks (includes result stalls)
PASS random_6: 3x1 * 1x4, 12 results, 48 clocks                         
PASS random_7: 6x6 * 6x3, 18 results, 389 clocks (includes result stalls)
PASS random_8: 1x3 * 3x2, 2 results, 20 clocks                         
PASS random_9: 4x8 * 8x1, 4 results, 119 clocks (includes result stalls)
PASS simultaneous_load_has_priority: 2x2 * 2x2, 4 results, 28 clocks                         
PASS reset abort during    computation
PASS recovery_after_compute_reset: 3x3 * 3x2, 6 results, 60 clocks                         
PASS reset abort during stalled result
PASS recovery_after_output_reset: 1x1 * 1x1, 1 results, 4 clocks                         
ALL SEQUENTIAL CORE TESTS PASS: 22 completed matrix jobs plus invalid-start/reset checks
- tb/tb_matmul_sequential.sv:322: Verilog $finish
- S i m u l a t i o n   R e p o r t: Verilator 5.54
- Verilator: $finish at 229us; walltime 0.007 s; speed 30.831 ms/s
- Verilator: cpu 0.007 s on 1 threads; allocated 2 MB
__MATMUL_SEQUENTIAL_FILE_028__

# ----- verification/protocol.log -----
cat > verification/protocol.log <<'__MATMUL_SEQUENTIAL_FILE_029__'
PASS protocol: initial READY (7 bytes)
PASS protocol: textbook 2x2 -> 19 22 / 43 50 (28 bytes)
PASS protocol: negative 1x1 (19 bytes)
PASS protocol: zero result after negative job (17 bytes)
PASS protocol: rectangular 3x5 by 5x2 (34 bytes)
PASS protocol: signed35 positive extreme 8589934592 (726 bytes)
PASS protocol: signed35 negative extreme -8589672448 (790 bytes)
PASS protocol: small matrix after 8x8 without reset (22 bytes)
PASS protocol: dimension zero (12 bytes)
PASS protocol: dimension greater than eight (12 bytes)
PASS protocol: negative dimension (12 bytes)
PASS protocol: zero inner dimension (12 bytes)
PASS protocol: invalid column dimension (12 bytes)
PASS protocol: sign-only token (12 bytes)
PASS protocol: invalid element character (12 bytes)
PASS protocol: positive signed16 overflow (12 bytes)
PASS protocol: negative signed16 overflow (12 bytes)
PASS protocol: lowercase m restarts a partial A matrix (19 bytes)
PASS protocol: M restarts while receiving dimensions (18 bytes)
PASS protocol: last B token needs a delimiter (18 bytes)
PASS protocol: TX stalls and RX ignored during computation (258 bytes)
PASS protocol: next job after stalled output (18 bytes)
PASS protocol: reset aborts computation and emits READY (7 bytes)
PASS protocol: recovery after compute reset (28 bytes)
PASS protocol: mode disable aborts computation (7 bytes)
PASS protocol: recovery after compute disable (18 bytes)
PASS protocol: reset aborts partial output (7 bytes)
PASS protocol: recovery after output reset (18 bytes)
PASS protocol: mode disable aborts partial output (7 bytes)
PASS protocol: recovery after output disable (28 bytes)
ALL MATRIX UART TESTS PASS: 30 protocol cases
- tb/tb_matrix_uart.sv:328: Verilog $finish
- S i m u l a t i o n   R e p o r t: Verilator 5.54
- Verilator: $finish at 477us; walltime 0.011 s; speed 45.328 ms/s
- Verilator: cpu 0.011 s on 1 threads; allocated 2 MB
__MATMUL_SEQUENTIAL_FILE_029__

# ----- verification/uart.log -----
cat > verification/uart.log <<'__MATMUL_SEQUENTIAL_FILE_030__'
PASS board: DIP3 debounce/mode and physical UART READY (7 bytes)
PASS board: full bit-level RX/TX 2x2 multiplication: [19 22; 43 50]
PASS board: DIP2 debounce/mode, physical RX '7', DIG1 segments f8
PASS board: reset outputs; 35 decoded UART TX frames passed 8N1 checks
ALL BOARD UART TESTS PASS
- tb/tb_board_uart.sv:150: Verilog $finish
- S i m u l a t i o n   R e p o r t: Verilator 5.54
- Verilator: $finish at 102ms; walltime 2.895 s; speed 35.355 ms/s
- Verilator: cpu 2.876 s on 1 threads; allocated 2 MB
__MATMUL_SEQUENTIAL_FILE_030__

chmod 755 tb/run.sh
printf '\nCreated sequential matrix project at: %s\n' "$PWD"
printf 'Top level: matmul | Device: EP4CE6E22C8 | Clock: 50 MHz\n'
printf 'From that directory:\n'
printf '  quartus matmul.qpf\n'
printf '  quartus_sh --flow compile matmul -c matmul\n'
printf '  bash tb/run.sh quick\n'
printf 'Read README.md for UART/GUI use and verification details.\n'
