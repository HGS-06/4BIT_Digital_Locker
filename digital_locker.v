// ================================================================
//  DIGITAL LOCKER SECURITY SYSTEM — 4-bit Password
//  Board   : Digilent CMOD S6 (Spartan-6 XC6SLX4, TQG144)
//  Clock   : 12 MHz (Pin C10)
//  Tool    : Xilinx ISE 14.x (Project Navigator)
//
//  COMPONENTS:
//    4 Toggle Switches        → password input (sw[3:0])
//    3 Push Buttons           → ENTER, SET, RESET
//    1 Red LED                → wrong password indicator
//    1 Buzzer                 → 3 wrong attempts alarm (2 sec)
//    1 LCD 16x2 (4-bit mode) → shows switch bits + status
//    1 Seven-Segment Display  → U=Unlocked, L=Locked, E=Set mode
// ================================================================

module digital_locker (
    input  wire       clk,        // 12 MHz onboard clock (C10)

    // Inputs
    input  wire [3:0] sw,         // 4 toggle switches
    input  wire       btn_enter,  // ENTER push button (active HIGH)
    input  wire       btn_set,    // SET   push button (active HIGH)
    input  wire       btn_reset,  // RESET push button (active HIGH)

    // LCD — 4-bit interface
    output reg        lcd_rs,     // Register Select
    output reg        lcd_rw,     // Read/Write (tied LOW = write)
    output reg        lcd_en,     // Enable pulse
    output reg  [3:0] lcd_d,      // Data bus DB7..DB4

    // Seven-Segment (Common Cathode, active HIGH)
    // seg[6]=a  seg[5]=b  seg[4]=c  seg[3]=d
    // seg[2]=e  seg[1]=f  seg[0]=g
    output reg  [6:0] seg,

    // Indicators
    output reg        led_wrong,  // RED LED — wrong password
    output reg        buzzer      // Buzzer  — 3 wrong attempts
);

// ================================================================
//  SECTION 1: CLOCK TIMING CONSTANTS  (12 MHz)
// ================================================================
localparam CLK_HZ   = 12_000_000;
localparam T_1US    = 12;             // 1 microsecond
localparam T_50US   = 600;            // 50 microseconds
localparam T_5MS    = 60_000;         // 5 milliseconds
localparam T_15MS   = 180_000;        // 15 milliseconds
localparam T_2SEC   = 24_000_000;     // 2 seconds (buzzer duration)

// ================================================================
//  SECTION 2: 7-SEGMENT PATTERNS  (Common Cathode)
// ================================================================
//                          a  b  c  d  e  f  g
localparam SEG_U  = 7'b0011111; // b,c,d,e,f  → U
localparam SEG_L  = 7'b0001110; // d,e,f      → L
localparam SEG_E  = 7'b1001111; // a,d,e,f,g  → E  (SET mode / idle)

// ================================================================
//  SECTION 3: BUTTON DEBOUNCE
//  Each button goes through a 16-bit shift register.
//  A clean HIGH is only registered when all 16 samples are HIGH.
//  Rising-edge pulse is then extracted for single-cycle triggering.
// ================================================================
reg [15:0] db_en, db_st, db_rs;
reg        c_en, c_st, c_rs;          // clean (debounced) levels
reg        p_en, p_st, p_rs;          // previous clean levels
reg        pulse_enter, pulse_set, pulse_reset;  // single-clock pulses

always @(posedge clk) begin
    db_en <= {db_en[14:0], btn_enter};
    db_st <= {db_st[14:0], btn_set};
    db_rs <= {db_rs[14:0], btn_reset};

    c_en <= &db_en;
    c_st <= &db_st;
    c_rs <= &db_rs;

    p_en <= c_en;  p_st <= c_st;  p_rs <= c_rs;

    pulse_enter <= c_en & ~p_en;
    pulse_set   <= c_st & ~p_st;
    pulse_reset <= c_rs & ~p_rs;
end

// ================================================================
//  SECTION 4: FSM STATE DEFINITIONS
// ================================================================
localparam ST_IDLE    = 3'd0; // Power-on, no password set
localparam ST_LOCK    = 3'd1; // Password set, waiting for entry
localparam ST_SET     = 3'd2; // User is setting new password
localparam ST_UNLOCK  = 3'd3; // Correct password → unlocked
localparam ST_WRONG   = 3'd4; // Wrong password (transient state)
localparam ST_LOCKOUT = 3'd5; // Locked out after 3 wrong attempts

reg [2:0]  state;
reg [3:0]  stored_pw;
reg [1:0]  wrong_count;
reg [31:0] buzz_timer;
reg        pw_saved;

// ================================================================
//  SECTION 5: MAIN FSM
// ================================================================
always @(posedge clk) begin

    if (pulse_reset) begin
        // Hard reset — clear everything
        state       <= pw_saved ? ST_LOCK : ST_IDLE;
        wrong_count <= 2'd0;
        led_wrong   <= 1'b0;
        buzzer      <= 1'b0;
        buzz_timer  <= 32'd0;
        seg         <= pw_saved ? SEG_L : SEG_E;
    end

    else begin

        // Buzzer auto-shutoff countdown
        if (buzz_timer > 0) begin
            buzz_timer <= buzz_timer - 1;
            buzzer     <= 1'b1;
        end else begin
            buzzer <= 1'b0;
        end

        case (state)

            // ----------------------------------------------------
            // ST_IDLE: No password configured yet
            //   7-seg → E
            //   Only SET button is active
            // ----------------------------------------------------
            ST_IDLE: begin
                seg       <= SEG_E;
                led_wrong <= 1'b0;
                if (pulse_set)
                    state <= ST_SET;
            end

            // ----------------------------------------------------
            // ST_LOCK: System locked, password exists
            //   7-seg → L
            //   SET   → go to SET mode
            //   ENTER → compare sw with stored_pw
            // ----------------------------------------------------
            ST_LOCK: begin
                seg       <= SEG_L;
                led_wrong <= 1'b0;
                if (pulse_set)
                    state <= ST_SET;
                else if (pulse_enter) begin
                    if (sw == stored_pw) begin
                        wrong_count <= 2'd0;
                        state       <= ST_UNLOCK;
                    end else
                        state <= ST_WRONG;
                end
            end

            // ----------------------------------------------------
            // ST_SET: Setting a new password
            //   7-seg → E
            //   User arranges switches to desired pattern
            //   ENTER → save sw as new password, go to LOCK
            // ----------------------------------------------------
            ST_SET: begin
                seg <= SEG_E;
                if (pulse_enter) begin
                    stored_pw   <= sw;
                    pw_saved    <= 1'b1;
                    wrong_count <= 2'd0;
                    led_wrong   <= 1'b0;
                    state       <= ST_LOCK;
                end
            end

            // ----------------------------------------------------
            // ST_UNLOCK: Correct password entered
            //   7-seg → U
            //   ENTER or SET → lock again
            // ----------------------------------------------------
            ST_UNLOCK: begin
                seg       <= SEG_U;
                led_wrong <= 1'b0;
                if (pulse_enter || pulse_set)
                    state <= ST_LOCK;
            end

            // ----------------------------------------------------
            // ST_WRONG: Wrong password
            //   LED turns ON
            //   Count wrong attempts; 3rd → LOCKOUT
            // ----------------------------------------------------
            ST_WRONG: begin
                led_wrong <= 1'b1;
                if (wrong_count == 2'd2) begin
                    buzz_timer  <= T_2SEC;
                    wrong_count <= 2'd0;
                    state       <= ST_LOCKOUT;
                end else begin
                    wrong_count <= wrong_count + 1'b1;
                    state       <= ST_LOCK;
                end
            end

            // ----------------------------------------------------
            // ST_LOCKOUT: Buzzer sounds for 2 seconds
            //   LED stays ON during buzzer
            //   Auto-returns to LOCK when buzzer ends
            //   Only RESET can interrupt
            // ----------------------------------------------------
            ST_LOCKOUT: begin
                seg       <= SEG_L;
                led_wrong <= 1'b1;
                if (buzz_timer == 0) begin
                    led_wrong <= 1'b0;
                    state     <= ST_LOCK;
                end
            end

            default: state <= ST_IDLE;
        endcase
    end
end

// ================================================================
//  SECTION 6: LCD CONTROLLER — 4-bit HD44780
//
//  What it shows:
//    Line 1 → "PW: XXXX"    (X = live switch bit)
//    Line 2 → "LOCKED" / "UNLOCKED" / "SET PW:" / "ERROR!!!"
//
//  Initialization sequence (HD44780 standard):
//    1. Wait 15 ms after power-on
//    2. Send 0x3 (8-bit attempt 1), wait 5 ms
//    3. Send 0x3 (8-bit attempt 2), wait 150 us
//    4. Send 0x2 (switch to 4-bit), wait 50 us
//    5. Send 0x28 (4-bit, 2-line, 5x8 font)
//    6. Send 0x0C (Display ON, cursor OFF)
//    7. Send 0x01 (Clear display)
//    8. Send 0x06 (Entry mode: increment, no shift)
//    Now LCD is ready.
// ================================================================

// LCD sub-FSM states
localparam LC_PWAIT  = 4'd0;   // power-on wait (15 ms)
localparam LC_I1     = 4'd1;   // init nibble 1
localparam LC_I1W    = 4'd2;   // wait after init nibble 1
localparam LC_I2     = 4'd3;   // init nibble 2
localparam LC_I2W    = 4'd4;   // wait after init nibble 2
localparam LC_I3     = 4'd5;   // switch to 4-bit nibble
localparam LC_I3W    = 4'd6;   // wait after 4-bit nibble
localparam LC_NH     = 4'd7;   // send high nibble
localparam LC_NHW    = 4'd8;   // wait after high nibble EN pulse
localparam LC_NL     = 4'd9;   // send low nibble
localparam LC_NLW    = 4'd10;  // wait after low nibble EN pulse
localparam LC_SETTLE = 4'd11;  // post-byte settle
localparam LC_IDLE   = 4'd12;  // idle — watch for refresh
localparam LC_NEXT   = 4'd13;  // fetch next message byte

reg [3:0]  lc;                 // LCD sub-FSM state
reg [31:0] lt;                 // LCD timer
reg [7:0]  lbyte;              // byte currently being sent
reg        lrs;                // RS for current byte (0=cmd, 1=data)

// Message buffer — 20 bytes
// Indices 0-9   : Line 1 characters
// Index   10    : 0xC0 command (jump to line 2)
// Indices 11-19 : Line 2 characters
reg [7:0] msg [0:19];
reg [4:0] mlen;    // total bytes in message
reg [4:0] midx;    // current byte index being sent

// Track changes to auto-refresh
reg [2:0] st_prv;
reg [3:0] sw_prv;
reg       do_refresh;

always @(posedge clk) begin
    st_prv     <= state;
    sw_prv     <= sw;
    do_refresh <= (state != st_prv) || (sw != sw_prv);
end

// ---- Build message (called as a task — synthesizable) ----
// Uses non-blocking assignments — safe inside always block
task build_msg;
    input [3:0] switches;
    input [2:0] fst;
    begin
        // Line 1: "PW: XXXX  "
        msg[0] <= 8'h50; // P
        msg[1] <= 8'h57; // W
        msg[2] <= 8'h3A; // :
        msg[3] <= 8'h20; // (space)
        msg[4] <= switches[3] ? 8'h31 : 8'h30; // bit 3
        msg[5] <= switches[2] ? 8'h31 : 8'h30; // bit 2
        msg[6] <= switches[1] ? 8'h31 : 8'h30; // bit 1
        msg[7] <= switches[0] ? 8'h31 : 8'h30; // bit 0
        msg[8] <= 8'h20;
        msg[9] <= 8'h20;
        // Cursor to line 2 (DDRAM address 0x40)
        msg[10] <= 8'hC0;
        // Line 2: status
        case (fst)
            ST_LOCK: begin
                msg[11]<=8'h4C; msg[12]<=8'h4F; msg[13]<=8'h43;
                msg[14]<=8'h4B; msg[15]<=8'h45; msg[16]<=8'h44;
                msg[17]<=8'h20; msg[18]<=8'h20; msg[19]<=8'h20;
            end
            ST_UNLOCK: begin
                msg[11]<=8'h55; msg[12]<=8'h4E; msg[13]<=8'h4C;
                msg[14]<=8'h4F; msg[15]<=8'h43; msg[16]<=8'h4B;
                msg[17]<=8'h45; msg[18]<=8'h44; msg[19]<=8'h20;
            end
            ST_SET: begin
                msg[11]<=8'h53; msg[12]<=8'h45; msg[13]<=8'h54;
                msg[14]<=8'h20; msg[15]<=8'h50; msg[16]<=8'h57;
                msg[17]<=8'h3A; msg[18]<=8'h20; msg[19]<=8'h20;
            end
            ST_WRONG, ST_LOCKOUT: begin
                msg[11]<=8'h45; msg[12]<=8'h52; msg[13]<=8'h52;
                msg[14]<=8'h4F; msg[15]<=8'h52; msg[16]<=8'h21;
                msg[17]<=8'h21; msg[18]<=8'h21; msg[19]<=8'h20;
            end
            default: begin  // ST_IDLE
                msg[11]<=8'h53; msg[12]<=8'h45; msg[13]<=8'h54;
                msg[14]<=8'h20; msg[15]<=8'h50; msg[16]<=8'h57;
                msg[17]<=8'h20; msg[18]<=8'h20; msg[19]<=8'h20;
            end
        endcase
        mlen <= 5'd20;
    end
endtask

// ---- LCD Sub-FSM (sequential, synthesizable) ----
always @(posedge clk) begin
    if (pulse_reset) begin
        lc     <= LC_PWAIT;
        lt     <= T_15MS;
        lcd_rs <= 0; lcd_rw <= 0; lcd_en <= 0; lcd_d <= 0;
        midx   <= 0;
    end
    else begin
        lcd_rw <= 0; // always write

        case (lc)

            // Power-on delay
            LC_PWAIT: begin
                if (lt == 0) lc <= LC_I1;
                else lt <= lt - 1;
            end

            // Init nibble 1: send 0x3 (8-bit mode attempt)
            LC_I1: begin
                lcd_rs <= 0; lcd_d <= 4'b0011; lcd_en <= 1;
                lt <= T_1US; lc <= LC_I1W;
            end
            LC_I1W: begin
                if (lt == 0) begin lcd_en<=0; lt<=T_5MS; lc<=LC_I2; end
                else lt <= lt - 1;
            end

            // Init nibble 2: repeat 0x3
            LC_I2: begin
                lcd_d <= 4'b0011; lcd_en <= 1;
                lt <= T_1US; lc <= LC_I2W;
            end
            LC_I2W: begin
                if (lt == 0) begin lcd_en<=0; lt<=T_50US; lc<=LC_I3; end
                else lt <= lt - 1;
            end

            // Init nibble 3: send 0x2 (switch to 4-bit)
            LC_I3: begin
                lcd_d <= 4'b0010; lcd_en <= 1;
                lt <= T_1US; lc <= LC_I3W;
            end
            LC_I3W: begin
                if (lt == 0) begin
                    lcd_en <= 0;
                    // Now send 0x28 as full 4-bit byte
                    lbyte <= 8'h28; lrs <= 0;
                    lt <= T_50US; lc <= LC_NH;
                end else lt <= lt - 1;
            end

            // ---- Send high nibble ----
            LC_NH: begin
                lcd_rs <= lrs;
                lcd_d  <= lbyte[7:4];
                lcd_en <= 1;
                lt <= T_1US; lc <= LC_NHW;
            end
            LC_NHW: begin
                if (lt == 0) begin lcd_en<=0; lt<=T_1US; lc<=LC_NL; end
                else lt <= lt - 1;
            end

            // ---- Send low nibble ----
            LC_NL: begin
                lcd_rs <= lrs;
                lcd_d  <= lbyte[3:0];
                lcd_en <= 1;
                lt <= T_1US; lc <= LC_NLW;
            end
            LC_NLW: begin
                if (lt == 0) begin
                    lcd_en <= 0;
                    // Clear/Home need 5ms, others 50us
                    lt <= (lbyte==8'h01 || lbyte==8'h02) ? T_5MS : T_50US;
                    lc <= LC_SETTLE;
                end else lt <= lt - 1;
            end

            // ---- Post-byte settle & decide next step ----
            LC_SETTLE: begin
                if (lt == 0) begin
                    case (lbyte)
                        8'h28: begin lbyte<=8'h0C; lrs<=0; lc<=LC_NH; end // → Display ON
                        8'h0C: begin lbyte<=8'h01; lrs<=0; lc<=LC_NH; end // → Clear
                        8'h01: begin lbyte<=8'h06; lrs<=0; lc<=LC_NH; end // → Entry mode
                        8'h06: begin                                        // Init done!
                                    build_msg(sw, state);
                                    midx<=0; lc<=LC_NEXT;
                               end
                        default: lc <= LC_NEXT;
                    endcase
                end else lt <= lt - 1;
            end

            // ---- Idle: watch for change, trigger refresh ----
            LC_IDLE: begin
                if (do_refresh) begin
                    build_msg(sw, state);
                    // Set cursor to home (line 1, position 0)
                    lbyte <= 8'h80; lrs <= 0;
                    midx  <= 0;
                    lc    <= LC_NH;
                end
            end

            // ---- Fetch next message byte and send ----
            LC_NEXT: begin
                if (midx < mlen) begin
                    lbyte <= msg[midx];
                    // msg[10] = 0xC0 is a command, rest are data
                    lrs   <= (midx == 5'd10) ? 1'b0 : 1'b1;
                    midx  <= midx + 1;
                    lc    <= LC_NH;
                end else begin
                    lc <= LC_IDLE; // message fully sent
                end
            end

            default: lc <= LC_IDLE;
        endcase
    end
end

// ================================================================
//  SECTION 7: POWER-ON INITIALIZATION
// ================================================================
initial begin
    state       = ST_IDLE;
    stored_pw   = 4'b0000;
    wrong_count = 2'd0;
    buzz_timer  = 32'd0;
    pw_saved    = 1'b0;
    seg         = SEG_E;
    led_wrong   = 1'b0;
    buzzer      = 1'b0;
    // LCD
    lcd_rs=0; lcd_rw=0; lcd_en=0; lcd_d=4'b0000;
    lc=LC_PWAIT; lt=T_15MS; midx=0; mlen=0;
end

endmodule
