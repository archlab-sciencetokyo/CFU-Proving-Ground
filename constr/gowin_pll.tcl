# CFU Proving Ground since 2025-02    Copyright(c) 2025 Archlab. Science Tokyo
# Released under the MIT license https://opensource.org/licenses/mit

# PLL equations and divider encodings: UG286, Gowin Clock User Guide.
# Device limits: DS100 (GW1N-9 C6/I5), DS102 (GW2A-18 C8/I7).
# https://cdn.gowinsemi.com.cn/UG286E.pdf
# https://cdn.gowinsemi.com.cn/DS100E.pdf
# https://cdn.gowinsemi.com.cn/DS102E.pdf
proc read_gowin_clock_mhz {config_path} {
    set fd [open $config_path r]
    set contents [read $fd]
    close $fd
    regsub -all {(?s)/\*.*?\*/} $contents {} contents
    set definitions {}
    foreach line [split $contents "\n"] {
        regsub {//.*$} $line {} line
        if {[regexp {^[ \t]*`define[ \t]+CLK_FREQ_MHZ(?:[ \t]|$)} $line]} {
            regsub {^[ \t]*`define[ \t]+CLK_FREQ_MHZ} $line {} value
            lappend definitions [string trim $value]
        }
    }
    if {[llength $definitions] != 1} {
        error "$config_path must contain exactly one CLK_FREQ_MHZ definition"
    }
    set freq [lindex $definitions 0]
    if {![regexp {^[1-9][0-9]*$} $freq]} {
        error "CLK_FREQ_MHZ must be a positive integer literal in MHz: '$freq'"
    }
    return $freq
}

proc gowin_rpll_device {part_name} {
    switch -- $part_name {
        GW1NR-LV9QN88PC6/I5 {
            return [dict create series GW1NR device GW1NR-9 package QFN88P \
                primitive GW1NR-9C pfd_min 3 pfd_max 400 \
                vco_min 400 vco_max 1200 out_max 600]
        }
        GW2AR-LV18QN88C8/I7 {
            return [dict create series GW2AR device GW2AR-18 package QFN88 \
                primitive GW2AR-18C pfd_min 3 pfd_max 500 \
                vco_min 500 vco_max 1250 out_max 625]
        }
        default { error "Unsupported Gowin rPLL part: $part_name" }
    }
}

proc select_gowin_rpll {freq part_name} {
    set limits [gowin_rpll_device $part_name]
    if {![regexp {^[1-9][0-9]*$} $freq]} {
        error "CLK_FREQ_MHZ must be a positive integer literal in MHz: '$freq'"
    }
    # Both boards have a 27 MHz oscillator. The GUI uses divisors 1..64;
    # the generated primitive encodes IDIV_SEL/FBDIV_SEL as divisor minus 1.
    # CLKOUT = 27 * fbdiv / idiv; PFD = 27 / idiv; VCO = CLKOUT * odiv.
    # Prefer the highest PFD, then the lowest legal VCO. Use integer arithmetic
    # so an inexact frequency is never silently accepted or rounded.
    for {set idiv 1} {$idiv <= 64} {incr idiv} {
        if {27 < [dict get $limits pfd_min] * $idiv ||
            27 > [dict get $limits pfd_max] * $idiv} { continue }
        if {($freq * $idiv) % 27 != 0} { continue }
        set fbdiv [expr {$freq * $idiv / 27}]
        if {$fbdiv < 1 || $fbdiv > 64 || $freq > [dict get $limits out_max]} {
            continue
        }
        foreach odiv {2 4 8 16 32 48 64 80 96 112 128} {
            set vco [expr {$freq * $odiv}]
            if {$vco >= [dict get $limits vco_min] &&
                $vco <= [dict get $limits vco_max]} {
                return [dict create idiv $idiv fbdiv $fbdiv odiv $odiv]
            }
        }
    }
    error "Cannot generate CLK_FREQ_MHZ=$freq MHz exactly from 27 MHz with the rPLL for $part_name within its divider/PFD/VCO limits. Choose a supported frequency (for example 75, 108, or 135 MHz)."
}

proc generate_gowin_rpll {output_dir part_name freq} {
    set device [gowin_rpll_device $part_name]
    set dividers [select_gowin_rpll $freq $part_name]
    set idiv [dict get $dividers idiv]
    set fbdiv [dict get $dividers fbdiv]
    set odiv [dict get $dividers odiv]
    set module_name Gowin_rPLL
    set file_name gowin_rpll

    # Search for GowinModGen in the GOWIN_IDE environment variable, or in the parent directory of the current executable.
    if {[info exists ::env(GOWIN_IDE)]} {
        set gowin_ide [file normalize $::env(GOWIN_IDE)]
    } else {
        # gw_sh normally resides in <GOWIN_IDE>/bin.
        set gowin_ide [file dirname [file dirname [file normalize [info nameofexecutable]]]]
    }
    set modgen [file join $gowin_ide bin GowinModGen]
    if {![file executable $modgen]} {
        error "GowinModGen not found: $modgen"
    }

    # Create the output directory and the .mod file for GowinModGen.
    file mkdir $output_dir
    set output_path "[file normalize $output_dir]/"
    set mod_path [file join $output_dir ${file_name}.mod]
    set mod_fd [open $mod_path w]

    # GowinModGen accepts the GUI's one-based IDIV/FBDIV values.
    puts $mod_fd "-series [dict get $device series]
-device [dict get $device device]
-device_version C
-package [dict get $device package]
-part_number $part_name

-mod_name $module_name
-file_name $file_name
-path $output_path
-type PLL
-rPll true
-file_type vlg
-ip_version 1.0
-dev_type [dict get $device primitive]
-dyn_idiv_sel false
-idiv_sel $idiv
-dyn_fbdiv_sel false
-fbdiv_sel $fbdiv
-dyn_odiv_sel false
-odiv_sel $odiv
-dyn_da_en true
-rst_sig false
-rst_sig_p false
-fclkin 27
-clkfb_sel 0
-en_lock true
-clkout_bypass false
-clkout_ft_dir 1
-en_clkoutp false
-clkoutp_bypass false
-en_clkoutd false
-clkoutd_bypass false
-en_clkoutd3 false"
    close $mod_fd

    puts "Generating $module_name: 27 MHz -> $freq MHz (IDIV=$idiv, FBDIV=$fbdiv, ODIV=$odiv)"
    if {[catch {exec $modgen -do $mod_path 2>@1} modgen_output]} {
        puts stderr $modgen_output
        error "GowinModGen failed"
    }
    puts $modgen_output

    set generated_verilog [file join $output_dir ${file_name}.v]
    if {![file exists $generated_verilog]} {
        error "Generated rPLL Verilog was not found: $generated_verilog"
    }

    # main.v enables `default_nettype none. GowinModGen emits legacy port
    # declarations, so make their net types explicit before compilation.
    set verilog_fd [open $generated_verilog r]
    set verilog_text [read $verilog_fd]
    close $verilog_fd
    set verilog_text [string map [list \
        "output clkout;" "output wire clkout;" \
        "output lock;"   "output wire lock;" \
        "input clkin;"   "input wire clkin;" \
    ] $verilog_text]
    set verilog_fd [open $generated_verilog w]
    puts -nonewline $verilog_fd $verilog_text
    close $verilog_fd

    foreach expected [list \
        "module Gowin_rPLL" \
        "output wire clkout;" \
        "output wire lock;" \
        "input wire clkin;" \
    ] {
        if {[string first $expected $verilog_text] < 0} {
            error "Generated rPLL does not contain expected setting: $expected"
        }
    }
    foreach {parameter expected} [list \
        IDIV_SEL [expr {$idiv - 1}] \
        FBDIV_SEL [expr {$fbdiv - 1}] \
        ODIV_SEL $odiv \
        FCLKIN {"27"} \
        DEVICE "\"[dict get $device primitive]\"" \
    ] {
        set pattern [format {\m%s\s*=\s*([^;]+);} $parameter]
        if {![regexp $pattern $verilog_text -> actual] ||
            [string trim $actual] ne $expected} {
            error "Generated rPLL does not contain expected setting: $parameter = $expected"
        }
    }

    puts "Generated rPLL: $generated_verilog"
    return $generated_verilog
}
