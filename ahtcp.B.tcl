# Version Desctiption
set version "Incast Simulation / FullTCP v.2 (ppt v.117)"

# Global counter for active connections (like serialization.tcl)
set ::active_connection_count 0

# Check Args Format
if {$argc != 11} {
  puts -nonewline "Usage: ns incast <actsrv-num> <advwnd-pkt> "
  puts -nonewline "<SRU-KB> <link_buf-pkt> <rto_min-ms> "
  puts -nonewline "<mb:e_buf_max-pkt> <mb:e_hop_max-num> <mb:e_bw-Gbps> <seed> "
  puts "<init_conn> <max_conn>"
  exit 1
}

puts "--- ${version} ---"

#################################################################
# Argments
# ActiveServerNum: $argv(0)
set actsvr_num [lindex $argv 0]
# Advertised Window size (pkt): $argv(1)
set adv_wnd [lindex $argv 1]
# SRU Size (Byte) ... only Payload: $argv(2)
set SRU [expr [lindex $argv 2] * 1024]
# Link Buffer (pkt): $argv(3)
set link_buf [lindex $argv 3]
# RTOmin (ms): $argv(4) ... default TCP is 200ms
set rtomin_ms [lindex $argv 4]
# Estimated Link Buffer Max in the NW: $argv(5)
set e_bufmax_pkt [lindex $argv 5]
# Estimated Hop Max in the NW: $argv(6)
set e_hopmax_num [lindex $argv 6]
# Estimated Link Speed: $argv(7)
set e_bw_Gbps [lindex $argv 7]
# Random Seed: $argv(8)
set seed [lindex $argv 8]
# Initial Connection Number: $argv(9)
set init_conn [lindex $argv 9]
# Maximum Connection Number: $argv(10)
set max_conn [lindex $argv 10]


################################################################
# Variables
# Create a simulator object
set ns [new Simulator]

###############################################################
## Network Definition
## Bandwidth (Gbps)
set bw_Gbps 10

## Cluster Size (max server num) - use actsvr_num to avoid creating unnecessary nodes
set cluster_size $actsvr_num

## Link Delay (us) where exists 1 switch
set link_del_us [expr (100 - \
		(2 * 1500 * 8 / (${bw_Gbps} * pow(10,9)) ) * pow(10,6) ) / 4]

## Background Traffic
set bgt_pkt_byte 1500
## ratio to Bandwidth (0.01 means 1Gbps * 0.01 = 10Mbps)
set bgt_total_rate 0.01

# Link Error Rate (Unit:pkt) 0.001 = 0.1% (a loss in 1000 pkt)
# set err_rate 0.001
set err_rate 0

# Base RTT : Propagation Delay and Transmission Delay of a Packet
#            where there is not any others packet. (across 2 nodes)
set base_RTT_us [expr ${link_del_us} * 4 + 2 * 1500 * 8 \
					 / (${bw_Gbps} * pow(10, 9)) * pow(10, 6)]
#puts "linkdel = ${link_del_us}us, x6 = [expr 6 * ${link_del_us}]us"


# Base BDP
set base_BDP_byte [expr ${base_RTT_us} * pow(10, -6) \
                        * ${bw_Gbps} * pow(10, 9) / 8]
set base_BDP_pkt [expr ${base_BDP_byte} / 1500]


# The number of packets of SRU
set SRU_pkt [expr ceil(${SRU}/1460.)]

# Total Size of All Servers SRU with TCP/IP Header and Handshake
set SRU_trans [expr (int($SRU / 1460) + 1) * 1500 + 40]
set Block_trans [expr ${SRU_trans} * ${actsvr_num}]

# Total size of all servers SRU without TCP/IP header and handshake
# but include one byte for SYN
set Block_bytes [expr (${SRU} + 1) * ${actsvr_num}]


## Decide RTO backoff type
## 1: Exponential backoff (default TCP)
## 2: Liner backoff
## 3: RTOdc backoff
Agent/TCP set bo_type_ 1 ;# (default 1)

## derive maxbackoff (2015/12/12)
# Case 1: Do nothing
set maxbackoff 64 ;# default

# Case 2: Optimized (only when smaller rtomin  timer is used)
set buf_del_max_ms [expr ${e_bufmax_pkt} * 1500 * 8 * ${e_hopmax_num} \
					 / (${e_bw_Gbps} * pow(10, 9)) * pow(10, 3)]

## 2016.4.3 Osada (RTOdc)
set rtodc_ms [expr ${buf_del_max_ms} + ${base_RTT_us} / pow(10, 3)]
puts "rtodc: ${rtodc_ms}ms"


if {${rtomin_ms} < 10} {
#	## 2016.3.20 Osada (RTOmax)
#	set rtomax_ms [expr ${buf_del_max_ms} + ${base_RTT_us} / pow(10, 3)]
#	puts "rtomax: ${rtomax_ms}ms"
#	Agent/TCP set maxrto_ [expr $rtomax_ms / pow(10, 3)] ; # (default 60 sec)

#	set maxbackoff [expr ceil(($base_RTT_us + $buf_del_max_ms * pow(10, 3)) \
#				     / max($base_RTT_us, $rtomin_ms * pow(10, 3)))]
#
## 2015.12.24 Osada (Normalizing)
#	if {$maxbackoff > 32} {
#		set maxbackoff 64
#	} elseif {$maxbackoff > 16} {
#		set maxbackoff 32
#	} elseif {$maxbackoff > 8} {
#		set maxbackoff 16
#	} elseif {$maxbackoff > 4} {
#		set maxbackoff 8
#	} elseif {$maxbackoff > 2} {
#		set maxbackoff 4
#	} elseif {$maxbackoff > 1} {
#		set maxbackoff 2
#	} else {
#		set maxbackoff 1
#	}
#
}


########################################################################
## Application Definition
## Barrier Synchronized Application (BSApp)class
Class BSApp
## Constructor
BSApp instproc init {args} {
	## Application ID
	$self set id 0

	## Attached Node
	$self set c_node 0

	## The number of servers
	$self set actsvr_num 0

	## Dummy Hash
	## tcp_ snk_ ftp_ flow_dest_ gp_

	## Send Queue for each flows and clusters (list)
	$self set sendq_ {}

	## Flag of finish: 0=off, 1=on
	$self set is_fin 0

	## Goodput calculation
	$self set prev_total_bytes 0
	$self set prev_time 1
  $self set gp_(0) -1
  $self set gp_(1) -1
  $self set gp_(2) -1
  $self set gp_(3) -1
  $self set gp_(4) -1
  $self set gp_max -1
  $self set gp_avg -1
  $self set gp_avg_max -1
  $self set locktime 0

	## Connection control
	$self set active_conn_ {}      ;# List of active connection indices
	$self set waiting_conn_ {}     ;# List of waiting connection indices
	$self set finished_conn_ {}    ;# List of finished connection indices
	$self set max_conn_ 0          ;# Maximum concurrent connections
	$self array set conn_status_ {}      ;# Status array: 0=waiting, 1=active, 2=finished
	$self set first_check_ 1       ;# Flag for first check() call

}

## Print Status for BSApp
BSApp instproc print {} {
	$self instvar id sendq_ active_conn_ waiting_conn_ finished_conn_
	puts -nonewline "$id\t |[llength $sendq_]| = $sendq_"
	puts -nonewline "\t Active: [llength $active_conn_]"
	puts "\t Waiting: [llength $waiting_conn_] Finished: [llength $finished_conn_]"
}

## Print connection status
BSApp instproc print_conn_status {} {
	global ns
	$self instvar id active_conn_ waiting_conn_ finished_conn_ actsvr_num
	set now [$ns now]
	puts -nonewline "${now}: App($id) - Active: [llength $active_conn_] / "
	puts -nonewline "Waiting: [llength $waiting_conn_] / "
	puts "Finished: [llength $finished_conn_] / Total: $actsvr_num"
}

#############################################
# Constants / Global Variable
set tick [expr pow(10, -7)]         ;    # 100ns
set qmon_interval [expr pow(10, -4)];    # 100us
Agent/TCP set trace_all_oneline_ true
Agent/TCP/FullTcp set segsize_ 1460
Agent/TCP/FullTcp set interval_ 0      ; # Delayed ACK interval: fedault 0.1 (100ms)
Agent/TCP/FullTcp set debug_ false;      # Added Sept. 16, 2007.
Agent/TCP/FullTcp set nodelay_ false;    # Nagle disable? (default: false)
Agent/TCP/FullTcp set segsperack_ true;  # (default: false)
Agent/TCP/FullTcp set sru_bytes_ ${SRU}
Agent/TCP/FullTcp set base_rtt_ [expr $base_RTT_us / pow(10, 6)] ; # (default 100us)
Agent/TCP set dcrto_ [expr $rtodc_ms / pow(10, 3)] ; # (default 60 sec)


# should be used with timestamp option
set is_ha true
Agent/TCP/FullTcp set is_ha_ $is_ha;     # default: false
Agent/TCP set timestamps_ true;        # default: false
Agent/TCP set ts_resetRTO_ true ;	     # default: false
					# Set to true to **back-off** RTO
					#   after any valid RTT measurement (with timestamp)
Agent/TCP/FullTcp set ts_option_size_ 0; # in bytes (default: 10)

# Use RTXREQ option (osada)
set is_rtxreq false
Agent/TCP/FullTcp set is_rtxreq_ $is_rtxreq;     # (default: false)

Agent/TCP set tcpTick_ $tick             ; # 100ns (default 0.01: 10ms)
Agent/TCP set minrto_ [expr $rtomin_ms * pow(10, -3)] ; # (default 0.2: 200ms)
Agent/TCP set rtxcur_init_ [expr $rtomin_ms * pow(10, -3)]


# Agent/TCP set maxbackoff_ $maxbackoff    ; # (default 64)

# set is_randomrto false
# Agent/TCP set is_randomrto_ $is_randomrto ; # (default false)

Queue/DropTail set queue_in_bytes_ true  ; # Default false
Queue/DropTail set mean_pktsize_ 1500    ; # Default 500

Trace set show_tcphdr_ 1; # trace-all shows tcp headers(default: 0)

set app_num 1                            ; # the number of BSApps

#############################################
# Random Model
# defaultRNG can effect C++ world.
global defaultRNG
$defaultRNG seed [expr ${seed} * ${actsvr_num} + 1]
set rng [new RNG]
# seed 0 equal to current OS time (UTC)
# so seed should be more than 1 for repeatability
$rng seed [expr ${seed} * ${actsvr_num} + 1]

expr srand (${seed})
##############################################
# Tracing Message (Optional)
puts -nonewline "ActServer: $actsvr_num, adv_wnd: ${adv_wnd}pkt, "
puts "SRU: ${SRU}B, link_buf: ${link_buf}pkt, "
puts -nonewline "RTOmin: ${rtomin_ms}ms, BaseRTT: ${base_RTT_us}us, "
puts "BaseBDP: ${base_BDP_pkt}pkt, Seed: $seed"
puts -nonewline "e_bufmax: ${e_bufmax_pkt}pkt, e_hopmax: ${e_hopmax_num}, "
puts "e_bw: ${e_bw_Gbps}Gbps"
puts "maxbackoff: ${maxbackoff}, buf_del_max: ${buf_del_max_ms}ms"
puts -nonewline "Connection Control: Init=$init_conn, Max=$max_conn, "
puts "Total=$actsvr_num"

##############################################
# Check Integrity of variables
if {${actsvr_num} > ${cluster_size}} {
	puts "Error: Too many servers (MAX: ${cluster_size})"
	exit 1
}
# Because of goodput calculation program (gp.c)
if {${actsvr_num} * ${app_num} > 8192} {
	puts -nonewline "Error: Too many applications (MAX: "
	puts "[expr 8192 / $actsvr_num])"
	exit 1
}
# Check connection limit parameters
if {${init_conn} > ${actsvr_num}} {
	puts "Error: Initial connections ($init_conn) cannot exceed total servers ($actsvr_num)"
	exit 1
}
if {${max_conn} > ${actsvr_num}} {
	puts "Error: Maximum connections ($max_conn) cannot exceed total servers ($actsvr_num)"
	exit 1
}
if {${init_conn} > ${max_conn}} {
	puts "Error: Initial connections ($init_conn) cannot exceed maximum connections ($max_conn)"
	exit 1
}
if {${init_conn} < 1} {
	puts "Error: Initial connections must be at least 1"
	exit 1
}
if {${max_conn} < 1} {
	puts "Error: Maximum connections must be at least 1"
	exit 1
}

##############################################
# Open the ns trace file and trace counter
set nf [open out.ns w]
$ns trace-all $nf
set ef [open out.et w]
$ns eventtrace-all $ef
set tf [open out.tcp w]
set qf [open out.q w]

proc finish {} {
	global ns nf ef tf qf
	$ns flush-trace
	close $nf
	close $tf
	close $ef
	close $qf
	puts "Done."
	exit 0
}

############################################
## Shuffle list using likely quick sort
proc shuffle { list } {
	if { [llength $list] < 2 } { return $list }
	set lft {}
	set rgt {}
	foreach item $list {
		if { rand() > 0.5 } {
          lappend lft $item
		} else {
          lappend rgt $item
		}
	}
	concat [shuffle $lft] [shuffle $rgt]
}

################################################
## Send SYN Packet
BSApp instproc send_syn {index time} {
	global ns base_RTT_us SRU svr_type_ cluster_size active_connection_count
	$self instvar id ftp_ req_ftp_ actsvr_num active_conn_ conn_status_ snk_ tcp_
	
	# Send SRU directly after connection establishment (like /256)
	puts "DEBUG: Client $index sending SRU directly at [expr $time + ${base_RTT_us} * pow(10, -6) / 2]"
	$ns at [expr $time + ${base_RTT_us} * pow(10, -6) / 2] \
		"[$self set ftp_($index)] send $SRU"
	
	# Mark as active (skip request phase, go directly to SRU sending)
	lappend active_conn_ $index
	set conn_status_($index) 3
	
	# Increment global counter (synchronous)
	incr active_connection_count
	
	$self print_conn_status
}

## Send SYN Packet belonging to the application
BSApp instproc send_next {} {
	global ns adv_wnd active_connection_count
	$self instvar sendq_ max_conn_ active_conn_ waiting_conn_
	
	# Start initial connections from sendq_ only (init_conn)
	set started 0
	while {[llength $sendq_] > 0} {
		set next_index [lindex $sendq_ 0]
		set sendq_ [lreplace $sendq_ 0 0]
		
		set before_count $active_connection_count
		$self send_syn $next_index 1.0
		incr started
		
		# Safety check: if counter didn't increase, something is wrong
		if {$active_connection_count == $before_count} {
			puts "WARNING: Counter didn't increase after send_syn!"
			break
		}
	}
	
	puts "send_next: started $started initial connections (Counter: $active_connection_count/$max_conn_)"
}

## Start new connections to fill up to max_conn
BSApp instproc start_next_conn {} {
	global ns active_connection_count
	$self instvar waiting_conn_ active_conn_ max_conn_
	
	# Like serialization.tcl: Use IF statement, NOT while loop
	# This ensures only ONE connection per call
	if {[llength $waiting_conn_] > 0 && $active_connection_count < $max_conn_} {
		set next_index [lindex $waiting_conn_ 0]
		set waiting_conn_ [lreplace $waiting_conn_ 0 0]
		$self send_syn $next_index [$ns now]
		puts "Started connection: $next_index (Counter: $active_connection_count/$max_conn_)"
	}
}

##########################################
## Attach TCP Agent to an application
BSApp instproc set_actsvr {actsvr_num_in init_conn max_conn_in} {
	global ns tf adv_wnd n_ cluster_size svr_type_
	$self instvar actsvr_num id c_node sendq_ max_conn_ conn_status_ 
	$self instvar tcp_ snk_ ftp_ req_ftp_

	set actsvr_num $actsvr_num_in
	set max_conn_ $max_conn_in
	puts -nonewline "appid ($id) set active servers (Total: $actsvr_num, "
	puts "Init: $init_conn, Max: $max_conn_)..."

	for {set i 0} {$i < $actsvr_num} {incr i} {
		## Single bidirectional connection (Client <-> Server)
		# Client-side: sends 1 byte request, receives SRU data
		set tcp_($i) [new Agent/TCP/FullTcp/Newreno]
		$tcp_($i) set fid_ [expr $i + $id * $actsvr_num]
		$tcp_($i) set window_ ${adv_wnd}
		$tcp_($i) attach-trace $tf
		$tcp_($i) trace maxseq_
		$tcp_($i) trace ack_
		$tcp_($i) trace seqno_
		$tcp_($i) trace curseq_
		
		# Request FTP (Client -> Server): sends 1 byte
		set req_ftp_($i) [new Application/FTP]
		$req_ftp_($i) attach-agent $tcp_($i)
		$req_ftp_($i) set type_ FTP
		
		# Data FTP (Server -> Client): sends SRU
		set ftp_($i) [new Application/FTP]
		$ftp_($i) attach-agent $tcp_($i)
		$ftp_($i) set type_ FTP
		
		# Server-side: receives request, sends SRU data
		set snk_($i) [new Agent/TCP/FullTcp]
		$snk_($i) set fid_ [expr $i + $id * $actsvr_num]
		
		## Attach agents to nodes
		$ns attach-agent $c_node $tcp_($i)
		$ns attach-agent \
			$n_([expr ($i + $id * $actsvr_num) % ${cluster_size}]) $snk_($i)

		## Initialize connection status: 0=waiting
		set conn_status_($i) 0

		## Insert into send queue (up to max connections)
		if {$i < $init_conn} {
			set sendq_ [linsert $sendq_ end $i]
		} else {
			$self instvar waiting_conn_
			lappend waiting_conn_ $i
		}

		## Establish connection (Client initiates)
		$ns connect $tcp_($i) $snk_($i)
		$snk_($i) listen
	}

	puts "done"
}


##############################################
## Create Switchs
set nx   [$ns node]            ;# Nodeid = 0

#############################################
## Create Clients
for {set i 0} {$i < $app_num} {incr i} {
	set nc_($i) [$ns node]     ;# Nodeid = 1 -- ${app_num}

	## Connecting and Setting LinkBuf of Clients
	$ns duplex-link $nx $nc_($i) ${bw_Gbps}Gb ${link_del_us}us DropTail
	$ns queue-limit $nx $nc_($i) ${link_buf}   ;# This is a bottleNeck
}

############################################
## Link Error Module between Switch and Client (only client 0)
set loss_module [new ErrorModel]
$loss_module unit pkt
$loss_module set rate_ $err_rate
set loss_random_variable [new RandomVariable/Uniform]
$loss_random_variable use-rng ${rng}
$loss_module ranvar ${loss_random_variable}
$loss_module drop-target [new Agent/Null]
$ns lossmodel $loss_module $nx $nc_(0)

## For Shuffling Servers Deployment Pattern
for {set i 0} {$i < $cluster_size} {incr i} {lappend svr_labels $i}
puts -nonewline "shuffle node..."
flush stdout
set svr_labels [shuffle $svr_labels]
puts "done"

## Create Server Nodes and Set Background Traffic
puts -nonewline "set node..."
flush stdout

for {set i 0} {$i < $cluster_size} {incr i} {
  set n_($i) [$ns node]
	set svr_label [lindex $svr_labels $i]
	#$ns duplex-link $nx $n_($i) ${bw_Gbps}Gb ${link_del_us}us DropTail
	$ns duplex-link $nx $n_($i) 1Gb ${link_del_us}us DropTail
	$ns queue-limit $n_($i) $nx 10000

	## For debug
	#puts "node $i is of cluster $svr_type_($i)"

	## For Backgroung Traffic
	set udp_($i) [new Agent/UDP]
	$udp_($i) set fid_ [expr $i + 8192]
	$udp_($i) set packetSize_ ${bgt_pkt_byte}
	$ns attach-agent $n_($i) $udp_($i)
	set cbr_($i) [new Application/Traffic/CBR]
	$cbr_($i) set rate_ \
		[expr ${bw_Gbps} * 1000 * ${bgt_total_rate} / ${cluster_size}]Mb
	$cbr_($i) set packetSize_ ${bgt_pkt_byte}
	$cbr_($i) set random_ 1.0
	$cbr_($i) attach-agent $udp_($i)
	set null_($i) [new Agent/Null]
	# FIXME: $nc_ is not yet defined here, commenting out
	#$ns attach-agent $nc_([expr $i % $app_num]) $null_($i)
	$ns attach-agent $nx $null_($i)
	$ns connect $udp_($i) $null_($i)

	## Start Background Traffic
	if {${bgt_total_rate} > 0} {
		$ns at [expr 1.0 + [$rng uniform 0 38400] * pow(10, -6)] \
			"$cbr_($i) start"
	}
}

puts "done"

## Create applications
for {set app_i 0} {$app_i < $app_num} {incr app_i} {
	set app_($app_i) [new BSApp]
	$app_($app_i) set id $app_i

	## Attach the application to the client node
	$app_($app_i) set c_node $nc_($app_i)

	## Set Servers and Create Flows belonging to the application
	$app_($app_i) set_actsvr $actsvr_num $init_conn $max_conn
}

## Start TCP Traffic (at least one flow per applications and clusters)
for {set i 0} {$i < $app_num} {incr i} {
	$app_($i) send_next
}



$ns at 0.0 "debug"
$ns at 1.0 "check_trans"
#$ns at 21.0 "finish"

####################################################################
## for Queue Monitoring
set qmon [$ns monitor-queue $nx $nc_(0) [open qm.out w] ${qmon_interval}]
[$ns link $nx $nc_(0)] queue-sample-timeout

proc check_qlen {} {
	global ns qf qmon
	set now [$ns now]

	$qmon instvar parrivals_ pdepartures_ pdrops_ pkts_
	$qmon instvar barrivals_ bdepartures_ bdrops_ size_
	# Unit: packet
	#puts $qf "$now\t[expr $parrivals_ - $pdepartures_ - $pdrops_]\t$pkts_"
	# Unit: byte
	puts $qf "$now\t[expr $barrivals_ - $bdepartures_ - $bdrops_]\t$size_"
}


###################################################################
## for checking transmission situation

## Each Application
BSApp instproc check {} {
	global ns Block_bytes is_ha is_rtxreq SRU active_connection_count base_RTT_us
	$self instvar actsvr_num snk_ is_fin id tcp_ req_snk_ ftp_
	$self instvar prev_time prev_total_bytes gp_ gp_max gp_avg  gp_avg_max locktime
	$self instvar active_conn_ finished_conn_ conn_status_ max_conn_ waiting_conn_ first_check_

	set interval_us 1000

	set now [$ns now]

	# Proactive fill: Start new connections if we're below max_conn
	# Skip on first check (to maintain init_conn behavior)
	if {$first_check_ == 0} {
		# Calculate deficit carefully to avoid exceeding max_conn
		set current_active $active_connection_count
		set deficit [expr $max_conn_ - $current_active]
		
		if {$deficit > 0 && [llength $waiting_conn_] > 0} {
			puts "DEBUG_FILL: current=$current_active, max=$max_conn_, deficit=$deficit, waiting=[llength $waiting_conn_]"
		}
		
		# Start connections one by one, checking after each
		set num_started 0
		while {$num_started < $deficit && [llength $waiting_conn_] > 0 && $active_connection_count < $max_conn_} {
			set next_index [lindex $waiting_conn_ 0]
			set waiting_conn_ [lreplace $waiting_conn_ 0 0]
			set before_count $active_connection_count
			$self send_syn $next_index $now
			incr num_started
			puts "DEBUG_FILL: Started conn $next_index, counter: $before_count -> $active_connection_count"
		}
		
		if {$num_started > 0} {
			puts "DEBUG_FILL: Total started $num_started connections"
		}
	}
	set first_check_ 0

	# Check each connection status and detect completed connections
	set total_bytes 0
	set active_bytes 0
	set num_finished_this_check 0
	foreach idx $active_conn_ {
		# No request checking needed - SRU is sent directly from send_syn
		# Skip to checking if client received SRU
		
		# Check if client received SRU, connection finished
		set client_rcvd [$snk_($idx) set rcv_nxt_]
		set total_bytes [expr $total_bytes + $client_rcvd]
		
		if {$client_rcvd >= $SRU && $conn_status_($idx) == 3} {
			set conn_status_($idx) 2  ;# Finished
			lappend finished_conn_ $idx
			
			# Decrement global counter with delay (to allow TCP close)
			set close_delay [expr $base_RTT_us * 4 * pow(10, -6)]
			$ns at [expr $now + $close_delay] "set active_connection_count \[expr \$active_connection_count - 1\]"
			incr num_finished_this_check
			puts "Connection $idx finished at $now (client_rcvd=$client_rcvd, Counter will decrease after ${close_delay}s)"
		} elseif {$conn_status_($idx) == 1 || $conn_status_($idx) == 3} {
			set active_bytes [expr $active_bytes + $client_rcvd]
		}
	}
	
	# Remove finished connections from active list
	set new_active_conn_ {}
	foreach idx $active_conn_ {
		if {$conn_status_($idx) == 1 || $conn_status_($idx) == 3} {
			lappend new_active_conn_ $idx
		}
	}
	set active_conn_ $new_active_conn_
	
	# Print status after removing finished connections
	# This ensures we capture the final state when all connections finish
	if {[llength $finished_conn_] > 0} {
		$self print_conn_status
	}

  #################################################################
	# Holding ACK (check for each flow) every interval
	#################################################################
		if {($is_ha == true || $is_rtxreq == true ) &&
			$now > $prev_time + $interval_us * pow(10, -6) } {
		# Decide client requested retransmission is needed or not
		# If there is long idel time, retransmission should be requested.

		# Calculate all goodputs (Unit: Mbps)
		if {$now - $prev_time == 0} {
		  set gp_mbps 0
		} else {
			set gp_mbps [expr (($total_bytes - $prev_total_bytes) * 8 \
									 / ($now - $prev_time)) * pow(10, -6)]
		}

		# Calculate moving average of goodputs (from 5 periods)
		set gp_(4) $gp_(3)
		set gp_(3) $gp_(2)
		set gp_(2) $gp_(1)
		set gp_(1) $gp_(0)
		set gp_(0) $gp_mbps

		if { $gp_max == -1 || $gp_(0) > $gp_max} {
			set gp_max $gp_(0)
		}
		set gp_sum 0
		set gp_num 0
    for {set i 0} {$i < 5} {incr i} {
			if {$gp_($i) != -1} {
					set gp_sum [expr $gp_sum + $gp_($i)]
				incr gp_num
			}
		}

		if {$gp_num == 0} {
			set gp_avg 0
			set gp_avg_old $gp_avg
		} else {
			set gp_avg_old $gp_avg
			set gp_avg [expr $gp_sum / $gp_num]
		}
		if {$gp_avg_max < $gp_avg} {
			set gp_avg_max $gp_avg
		}

		# for debug
    puts "$now: 0=$gp_(0), 1=$gp_(1), 2=$gp_(2), 3=$gp_(3), 4=$gp_(4)"
    #puts "\tsum=$gp_sum, num=$gp_num, AVG=$gp_avg, MAX=$gp_max"
    puts "\tAVG=$gp_avg, AVG_OLD=$gp_avg_old, AVG_MAX=$gp_avg_max, MAX=$gp_max"

		# If lower goodputs are detected,
		# request retransmission for all active clients
		if { $now > $locktime && $gp_(0) == 0 || $gp_avg < $gp_avg_max * 0.25} {
			# For each active client that does not receive all SRU yet,
			# request retransmission
			foreach idx $active_conn_ {
				set rcvd_bytes [$snk_($idx) set rcv_nxt_]
				if {$rcvd_bytes < $SRU} {
					$snk_($idx) req-rtx
				}
			}
			set locktime [expr $now + $interval_us * 3 * pow(10, -6)]
			set gp_max $gp_avg
			set gp_avg_max -1
		}

	# Record received bytes and time
  	set prev_total_bytes $total_bytes
	  set prev_time $now
	}  ;# End of is_ha_

	# if the all flows are finished, mark as $is_fin = ON
	if {[llength $finished_conn_] >= $actsvr_num && $is_fin == 0} {
		set is_fin 1 ;# ON
		puts "time: [$ns now] app($id) is finished. Total: [llength $finished_conn_]/$actsvr_num"
	}
}


## Global
proc check_trans {} {
	global ns cbr_ cluster_size app_ app_num qmon_interval

	set next_time [expr 20 * pow(10, -6)]
	set now [$ns now]
	set is_fin 1  ;# ON

	# check all application's traffic only where there are alive
	for {set i 0} {$i < $app_num} {incr i} {
		# check if the flow has outstanding data
		if {[$app_($i) set is_fin] == 0} {
			$app_($i) check
			set is_fin 0
		}
	}

  	# if all application is finished, stop the simulation after 0.1ms
	# else it prepares next checking
    if {$is_fin == 1} {
		flush stdout
		for {set i 0} {$i < $cluster_size} {incr i} {
			$ns at [expr $now + $next_time] "$cbr_($i) stop"
		}
		puts -nonewline "wait..."
		$ns at [expr $now + 0.1] "finish"
	} else {
		$ns at [expr $now + $next_time] "check_trans"
		for {set i 0} {$i < $next_time} {set i [expr $i + $qmon_interval]} {
			$ns at [expr $now + $i] "check_qlen"
		}
	}
}

proc debug {} {
    global ns
    set next_time 0.5
    set now [$ns now]
	if {$now == int($now)} {
		puts -nonewline "$now"
	} else {
		puts -nonewline "."
	}
    flush stdout
    $ns at [expr $now+$next_time] "debug"
}

#Run the simulation
puts "run..."
$ns run
