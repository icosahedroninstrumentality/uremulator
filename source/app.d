import std.algorithm;
import std.stdio;
import std.math;
import std.conv : to;
import types;

import core.thread : Thread;
const async = (void delegate () fn) => new Thread(fn).start();

struct JobHeader {
	UInt id = 0;
	UInt gmAccessStart = 0;
	UInt gmAccessEnd = 0;
	UInt executionPointer = 0;
}

struct GlobalMemorySchedule {
	Entry[2] source = [0, 0];
	Entry[2] destination = [0, 0];
	enum State { None, Sync, Pull, Push, Replace, init = None }
	UInt replacer = 0;
	State state = State.None;
}

const UInt nodeCount = 1024;
const UInt GM_SIZE_E = 0x1000000;
const UInt LM_SIZE_E = 0x10000;

class Node {
	@nogc __gshared Entry[] globalMemory;
	@nogc private static Node[] nodes;
	static start () {
		{
			writeln("Initializing nodes ...");
			for (UInt i = 0; i < nodeCount; i++) {
				Node node = new Node();
				node.id = i;
				nodes ~= node;
			}
			writeln("Initialized nodes");
		}
		{
			writeln("Allocating GM ...");
			globalMemory.length = GM_SIZE_E;
			writeln("Allocated GM");
		}
		{
			writeln("Loading gm.in.bin ...");
			import std.file;
			if (!exists("gm.in.bin")) throw new Error("File gm.in.bin is required at CWD to start emulation");
			const UInt[] input = cast (const UInt[]) std.file.read("gm.in.bin");
			globalMemory[0 .. input.length] = input;
			writeln("Loaded gm.in.bin");
		}
		writeln("Starting emulation");
		while (true) {
			Node.advanceAll();
		}
		{
			writeln("Saving gm.out.bin");
			import std.file;
			std.file.write("gm.out.bin", globalMemory);
		}
	}

	@property private static UInt jobs () {
		return globalMemory[0];
	}

	@property private static void jobs (UInt value) {
		globalMemory[0] = value;
	}

	static UInt steps = 0;

	// scheduler
	private static void advanceAll () {
		// Pull ís faster IRL, so first pull, then push
		foreach (Node node; nodes) node.sync();
		foreach (Node node; nodes) node.pull();
		foreach (Node node; nodes) node.push();
		foreach (Node node; nodes) node.replace();
		// Advance UPU
		globalMemory[0] = max(globalMemory[0], nodeCount);
		foreach (Node node; nodes) {
		    UInt job = ((node.id + steps) % max(jobs, nodeCount)) + 1;
		    if (globalMemory[job] == 0) continue;
		    node.assign(job, globalMemory[job]);
		}
		import core.time;
		Thread.sleep(500.nsecs);
		steps++;
	}

	struct Register {
		bool held = false;
		UInt value = 0;
	}

	Register r0;
	Register r1;
	Register r2;
	Register r3;

	UInt id;
	JobHeader currentJob;

	Entry[0x10000] localMemory;
	GlobalMemorySchedule globalMemorySchedule;

	public void assign (UInt job, UInt offset) {
		writeln("# ", job, " @ ", offset, " → ", id);
		currentJob.id               = globalMemory[offset    ];
		currentJob.gmAccessStart    = globalMemory[offset + 1];
		currentJob.gmAccessEnd      = globalMemory[offset + 2];
		currentJob.executionPointer = globalMemory[offset + 3];
		cycle = Location.Global;
		advance();
		globalMemory[offset + 3] = currentJob.executionPointer;
	}

	enum Location { Local, Global }
	Location cycle;

	public void advance (UInt localOffset = 0) {
		localMemory[0] = GM_SIZE_E;
		localMemory[1] = LM_SIZE_E;
		UInt instruction;
		if (cycle == Location.Global) {
			if (currentJob.executionPointer < currentJob.gmAccessStart) return exit();
			if (currentJob.executionPointer > currentJob.gmAccessEnd) return exit();
			instruction = globalMemory[currentJob.executionPointer];
		} else {
			instruction = loopBody[localOffset];
		}
		if (!r0.held) r0.value = (instruction      ) & 0xFFFF; r0.held = false;
		if (!r1.held) r1.value = (instruction >> 16) & 0xFFFF; r1.held = false;
		if (!r2.held) r2.value = (instruction >> 32) & 0xFFFF; r2.held = false;
		if (!r3.held) r3.value = (instruction >> 48) & 0xFFFF; r3.held = false;

		switch (r0.value) {
			default: return;
			case 0x0000: return;
			case 0x0001: currentJob.executionPointer = r1.value; return;
			case 0x0002: (r2.value != 0) ? currentJob.executionPointer = r1.value : 0; return;
			case 0x0003: currentJob.executionPointer += r1.value; return;
			case 0x0004: return exit();

			case 0x0100: return _ISA_Memory_SetLocal();
			case 0x0101: return _ISA_Memory_SetGlobal();
			case 0x0102: return; // TODO
			case 0x0110: return _ISA_Memory_Local2Local();
			case 0x0111: return _ISA_Memory_Local2Global();
			case 0x0112: return; // TODO
			case 0x0113: return _ISA_Memory_Global2Local();
			case 0x0114: return _ISA_Memory_Global2Global();
			case 0x0115: return; // TODO
			case 0x0116: return; // TODO
			case 0x0117: return; // TODO
			case 0x0118: return; // TODO

			case 0x200: return _ISA_Bitmanip_BitwiseNOT();
			case 0x201: return _ISA_Bitmanip_BitwiseAND();
			case 0x202: return _ISA_Bitmanip_BitwiseOR();
			case 0x203: return _ISA_Bitmanip_BitwiseXOR();
			case 0x210: return _ISA_Bitmanip_ShiftLeft();
			case 0x211: return _ISA_Bitmanip_ShiftRight();

			case 0x300: return _ISA_UInt_Add();
			case 0x301: return _ISA_UInt_Subtract();
			case 0x302: return _ISA_UInt_Multiply();
			case 0x303: return _ISA_UInt_Divide();
			case 0x304: return _ISA_UInt_Power();
			case 0x305: return _ISA_UInt_Root();
			case 0x310: return _ISA_UInt_Min();
			case 0x311: return _ISA_UInt_Max();
			case 0x312: return _ISA_UInt_Modulo();
			case 0x313: return _ISA_UInt_Swap();
			case 0x320: return _ISA_UInt_Equals();
			case 0x321: return _ISA_UInt_NotEquals();
			case 0x341: return _ISA_UInt_ToInt();
			case 0x342: return _ISA_UInt_ToFloat();
			
			case 0x400: return _ISA_Int_Add();
			case 0x401: return _ISA_Int_Subtract();
			case 0x402: return _ISA_Int_Multiply();
			case 0x403: return _ISA_Int_Divide();
			case 0x404: return _ISA_Int_Power();
			case 0x405: return _ISA_Int_Root();
			case 0x410: return _ISA_Int_Min();
			case 0x411: return _ISA_Int_Max();
			case 0x412: return _ISA_Int_Modulo();
			case 0x413: return _ISA_Int_Swap();
			case 0x420: return _ISA_Int_Equals();
			case 0x421: return _ISA_Int_NotEquals();
			case 0x440: return _ISA_Int_ToUInt();
			case 0x442: return _ISA_Int_ToFloat();

			case 0x500: return _ISA_Float_Add();
			case 0x501: return _ISA_Float_Subtract();
			case 0x502: return _ISA_Float_Multiply();
			case 0x503: return _ISA_Float_Divide();
			case 0x504: return _ISA_Float_Power();
			case 0x505: return _ISA_Float_Root();
			case 0x510: return _ISA_Float_Min();
			case 0x511: return _ISA_Float_Max();
			case 0x512: return _ISA_Float_Modulo();
			case 0x513: return _ISA_Float_Swap();
			case 0x520: return _ISA_Float_Equals();
			case 0x521: return _ISA_Float_NotEquals();
			case 0x540: return _ISA_Float_ToUInt();
			case 0x541: return _ISA_Float_ToInt();

			case 0x600: return _ISA_Meta_Load();
			case 0x601: return _ISA_Meta_Replace();
			case 0x610: return _ISA_Meta_LoopHead();
			case 0x611: return exit(); // this should not reach eval
		}
	}

	Entry[256] loopBody;
	UInt loopSize = 0;
	
	void _ISA_Meta_LoopHead () {
		if (cycle == Location.Local) exit();
		loopSize = 0;
		bool closed = false;
		for (UInt i = 0; i < 256; i++) {
			if ((localMemory[currentJob.executionPointer + i + 1] & 0xFFFF) == 0x611) {
				closed = true;
				currentJob.executionPointer += loopSize + 2; // skip LoopHead and LoopEnd
				for (UInt n = 0; n < loopSize; n++)	{
					cycle = Location.Local;
					advance(n);
				}
				return;
			}
			loopBody[i] = localMemory[currentJob.executionPointer + i + 1];
		}
		exit();
	}
	
	void _ISA_Meta_Replace () {
		Register[4] r = [r0, r1, r2, r3];
		for (UInt i = 0; i < 4; i++) {
			UInt flag = r2.value & (cast (UInt) 1 >> i);
			if (flag == 0) continue;
			r[i].held = true;
			r[i].value = r1.value;
		}
	}

	void _ISA_Meta_Load () {
		if (r1.value > 0xFFFF) return exit();
		Entry replacement = localMemory[r1.value];
		Register[4] r = [r0, r1, r2, r3];
		for (UInt i = 0; i < 4; i++) {
			UInt flag = r2.value & (cast (UInt) 1 >> i);
			if (flag == 0) continue;
			r[i].held = true;
			r[i].value = replacement;
		}
	}

	@trusted
	ref Float memFloat(size_t idx)
	{
	    return *cast(Float*) &localMemory[idx];
	}

	void _ISA_Float_ToInt () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF) return exit();
		memFloat(r2.value) = cast (Int) memFloat(r1.value);
		currentJob.executionPointer++;
	}

	void _ISA_Float_ToUInt () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF) return exit();
		memFloat(r2.value) = cast (UInt) memFloat(r1.value);
		currentJob.executionPointer++;
	}

	void _ISA_Float_NotEquals () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF || r3.value > 0xFFFF) return exit();
		memFloat(r3.value) = memFloat(r1.value) == memFloat(r2.value) ? 0 : 1;
		currentJob.executionPointer++;
	}

	void _ISA_Float_Equals () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF || r3.value > 0xFFFF) return exit();
		memFloat(r3.value) = memFloat(r1.value) == memFloat(r2.value) ? 1 : 0;
		currentJob.executionPointer++;
	}

	void _ISA_Float_Swap () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF) return exit();
		immutable Float a = memFloat(r1.value);
		immutable Float b = memFloat(r2.value);
		switch (r3.value) {
			default: return;
			case 0: if (a > b) {memFloat(r1.value) = b; memFloat(r2.value) = a;} return;
			case 1: if (a < b) {memFloat(r1.value) = b; memFloat(r2.value) = a;} return;
			case 2: if (a != 0) {memFloat(r1.value) = b; memFloat(r2.value) = a;} return;
			case 3: if (b != 0) {memFloat(r1.value) = b; memFloat(r2.value) = a;} return;
		}
		currentJob.executionPointer++;
	}

	void _ISA_Float_Modulo () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF || r3.value > 0xFFFF) return exit();
		memFloat(r3.value) = memFloat(r1.value) % memFloat(r2.value);
		currentJob.executionPointer++;
	}

	void _ISA_Float_Max () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF || r3.value > 0xFFFF) return exit();
		memFloat(r3.value) = max(memFloat(r1.value), memFloat(r2.value));
		currentJob.executionPointer++;
	}

	void _ISA_Float_Min () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF || r3.value > 0xFFFF) return exit();
		memFloat(r3.value) = min(memFloat(r1.value), memFloat(r2.value));
		currentJob.executionPointer++;
	}

	void _ISA_Float_Root () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF || r3.value > 0xFFFF) return exit();
		memFloat(r3.value) = cast (Float) pow(cast (Float) memFloat(r1.value), 1.0 / cast (Float) (memFloat(r2.value)));
		currentJob.executionPointer++;
	}

	void _ISA_Float_Power () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF || r3.value > 0xFFFF) return exit();
		memFloat(r3.value) = pow(memFloat(r1.value), memFloat(r2.value));
		currentJob.executionPointer++;
	}

	void _ISA_Float_Divide () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF || r3.value > 0xFFFF) return exit();
		memFloat(r3.value) = memFloat(r1.value) / memFloat(r2.value);
		currentJob.executionPointer++;
	}

	void _ISA_Float_Multiply () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF || r3.value > 0xFFFF) return exit();
		memFloat(r3.value) = memFloat(r1.value) * memFloat(r2.value);
		currentJob.executionPointer++;
	}

	void _ISA_Float_Subtract () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF || r3.value > 0xFFFF) return exit();
		memFloat(r3.value) = memFloat(r1.value) - memFloat(r2.value);
		currentJob.executionPointer++;
	}

	void _ISA_Float_Add () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF || r3.value > 0xFFFF) return exit();
		memFloat(r3.value) = memFloat(r1.value) + memFloat(r2.value);
		currentJob.executionPointer++;
	}

	@trusted
	ref Int memInt(size_t idx)
	{
	    return *cast(Int*) &localMemory[idx];
	}

	void _ISA_Int_ToFloat () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF) return exit();
		memInt(r2.value) = cast (Float) memInt(r1.value);
		currentJob.executionPointer++;
	}

	void _ISA_Int_ToUInt () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF) return exit();
		memInt(r2.value) = cast (UInt) memInt(r1.value);
		currentJob.executionPointer++;
	}

	void _ISA_Int_NotEquals () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF || r3.value > 0xFFFF) return exit();
		memInt(r3.value) = memInt(r1.value) == memInt(r2.value) ? 0 : 1;
		currentJob.executionPointer++;
	}

	void _ISA_Int_Equals () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF || r3.value > 0xFFFF) return exit();
		memInt(r3.value) = memInt(r1.value) == memInt(r2.value) ? 1 : 0;
		currentJob.executionPointer++;
	}

	void _ISA_Int_Swap () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF) return exit();
		immutable Int a = memInt(r1.value);
		immutable Int b = memInt(r2.value);
		switch (r3.value) {
			default: return;
			case 0: if (a > b) {memInt(r1.value) = b; memInt(r2.value) = a;} return;
			case 1: if (a < b) {memInt(r1.value) = b; memInt(r2.value) = a;} return;
			case 2: if (a != 0) {memInt(r1.value) = b; memInt(r2.value) = a;} return;
			case 3: if (b != 0) {memInt(r1.value) = b; memInt(r2.value) = a;} return;
		}
		currentJob.executionPointer++;
	}

	void _ISA_Int_Modulo () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF || r3.value > 0xFFFF) return exit();
		memInt(r3.value) = memInt(r1.value) % memInt(r2.value);
		currentJob.executionPointer++;
	}

	void _ISA_Int_Max () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF || r3.value > 0xFFFF) return exit();
		memInt(r3.value) = max(memInt(r1.value), memInt(r2.value));
		currentJob.executionPointer++;
	}

	void _ISA_Int_Min () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF || r3.value > 0xFFFF) return exit();
		memInt(r3.value) = min(memInt(r1.value), memInt(r2.value));
		currentJob.executionPointer++;
	}

	void _ISA_Int_Root () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF || r3.value > 0xFFFF) return exit();
		memInt(r3.value) = cast (Int) pow(cast (Float) memInt(r1.value), 1.0 / cast (Float) (memInt(r2.value)));
		currentJob.executionPointer++;
	}

	void _ISA_Int_Power () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF || r3.value > 0xFFFF) return exit();
		memInt(r3.value) = pow(memInt(r1.value), memInt(r2.value));
		currentJob.executionPointer++;
	}

	void _ISA_Int_Divide () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF || r3.value > 0xFFFF) return exit();
		memInt(r3.value) = memInt(r1.value) / memInt(r2.value);
		currentJob.executionPointer++;
	}

	void _ISA_Int_Multiply () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF || r3.value > 0xFFFF) return exit();
		memInt(r3.value) = memInt(r1.value) * memInt(r2.value);
		currentJob.executionPointer++;
	}

	void _ISA_Int_Subtract () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF || r3.value > 0xFFFF) return exit();
		memInt(r3.value) = memInt(r1.value) - memInt(r2.value);
		currentJob.executionPointer++;
	}

	void _ISA_Int_Add () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF || r3.value > 0xFFFF) return exit();
		memInt(r3.value) = memInt(r1.value) + memInt(r2.value);
		currentJob.executionPointer++;
	}

	void _ISA_UInt_ToFloat () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF) return exit();
		localMemory[r2.value] = cast (Float) localMemory[r1.value];
		currentJob.executionPointer++;
	}

	void _ISA_UInt_ToInt () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF) return exit();
		localMemory[r2.value] = cast (Int) localMemory[r1.value];
		currentJob.executionPointer++;
	}

	void _ISA_UInt_NotEquals () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF || r3.value > 0xFFFF) return exit();
		localMemory[r3.value] = localMemory[r1.value] == localMemory[r2.value] ? 0 : 1;
		currentJob.executionPointer++;
	}

	void _ISA_UInt_Equals () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF || r3.value > 0xFFFF) return exit();
		localMemory[r3.value] = localMemory[r1.value] == localMemory[r2.value] ? 1 : 0;
		currentJob.executionPointer++;
	}

	void _ISA_UInt_Swap () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF) return exit();
		immutable UInt a = localMemory[r1.value];
		immutable UInt b = localMemory[r2.value];
		switch (r3.value) {
			default: return;
			case 0: if (a > b) {localMemory[r1.value] = b; localMemory[r2.value] = a;} return;
			case 1: if (a < b) {localMemory[r1.value] = b; localMemory[r2.value] = a;} return;
			case 2: if (a != 0) {localMemory[r1.value] = b; localMemory[r2.value] = a;} return;
			case 3: if (b != 0) {localMemory[r1.value] = b; localMemory[r2.value] = a;} return;
		}
		currentJob.executionPointer++;
	}

	void _ISA_UInt_Modulo () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF || r3.value > 0xFFFF) return exit();
		localMemory[r3.value] = localMemory[r1.value] % localMemory[r2.value];
		currentJob.executionPointer++;
	}

	void _ISA_UInt_Max () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF || r3.value > 0xFFFF) return exit();
		localMemory[r3.value] = max(localMemory[r1.value], localMemory[r2.value]);
		currentJob.executionPointer++;
	}

	void _ISA_UInt_Min () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF || r3.value > 0xFFFF) return exit();
		localMemory[r3.value] = min(localMemory[r1.value], localMemory[r2.value]);
		currentJob.executionPointer++;
	}

	void _ISA_UInt_Root () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF || r3.value > 0xFFFF) return exit();
		localMemory[r3.value] = cast (UInt) pow(
			cast (Float) localMemory[r1.value],
			1.0 / cast (Float) (localMemory[r2.value])
		);
		currentJob.executionPointer++;
	}

	void _ISA_UInt_Power () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF || r3.value > 0xFFFF) return exit();
		localMemory[r3.value] = pow(localMemory[r1.value], localMemory[r2.value]);
		currentJob.executionPointer++;
	}

	void _ISA_UInt_Divide () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF || r3.value > 0xFFFF) return exit();
		localMemory[r3.value] = localMemory[r1.value] / localMemory[r2.value];
		currentJob.executionPointer++;
	}

	void _ISA_UInt_Multiply () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF || r3.value > 0xFFFF) return exit();
		localMemory[r3.value] = localMemory[r1.value] * localMemory[r2.value];
		currentJob.executionPointer++;
	}

	void _ISA_UInt_Subtract () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF || r3.value > 0xFFFF) return exit();
		localMemory[r3.value] = localMemory[r1.value] - localMemory[r2.value];
		currentJob.executionPointer++;
	}

	void _ISA_UInt_Add () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF || r3.value > 0xFFFF) return exit();
		localMemory[r3.value] = localMemory[r1.value] + localMemory[r2.value];
		currentJob.executionPointer++;
	}

	void _ISA_Bitmanip_ShiftRight () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF || r3.value > 0xFFFF) return exit();
		localMemory[r3.value] = localMemory[r1.value] >> localMemory[r2.value];
		currentJob.executionPointer++;
	}

	void _ISA_Bitmanip_ShiftLeft () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF || r3.value > 0xFFFF) return exit();
		localMemory[r3.value] = localMemory[r1.value] << localMemory[r2.value];
		currentJob.executionPointer++;
	}

	void _ISA_Bitmanip_BitwiseXOR () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF || r3.value > 0xFFFF) return exit();
		localMemory[r3.value] = localMemory[r1.value] ^ localMemory[r2.value];
		currentJob.executionPointer++;
	}

	void _ISA_Bitmanip_BitwiseOR () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF || r3.value > 0xFFFF) return exit();
		localMemory[r3.value] = localMemory[r1.value] | localMemory[r2.value];
		currentJob.executionPointer++;
	}

	void _ISA_Bitmanip_BitwiseAND () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF || r3.value > 0xFFFF) return exit();
		localMemory[r3.value] = localMemory[r1.value] & localMemory[r2.value];
		currentJob.executionPointer++;
	}

	void _ISA_Bitmanip_BitwiseNOT () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF) return exit();
		localMemory[r2.value] = ~localMemory[r1.value];
		currentJob.executionPointer++;
	}

	void _ISA_Memory_Global2Global () {
		if (r1.value < currentJob.gmAccessStart || r2.value >= currentJob.gmAccessEnd) return exit();
		if (r2.value >= GM_SIZE_E) return exit();
		if (r1.value > r2.value) return exit();
		UInt size = r2.value - r1.value + 1;
		if (r3.value < currentJob.gmAccessStart) return exit();
		if (r3.value + size - 1 >= currentJob.gmAccessEnd) return exit();
		if (r3.value + size - 1 >= GM_SIZE_E) return exit();
		globalMemorySchedule.source = [r1.value, r2.value];
		globalMemorySchedule.destination = [r3.value, r3.value + size - 1];
		globalMemorySchedule.state = GlobalMemorySchedule.State.Push;
		currentJob.executionPointer++;
	}
	
	void _ISA_Memory_Global2Local () {
		if (r1.value < currentJob.gmAccessStart || r2.value >= currentJob.gmAccessEnd) return exit();
		if (r2.value >= GM_SIZE_E) return exit();
		if (r1.value > r2.value) return exit();
		UInt size = r2.value - r1.value + 1;
		if (r3.value + size - 1 > 0xFFFF) return exit();
		globalMemorySchedule.source = [r1.value, r2.value];
		globalMemorySchedule.destination = [r3.value, r3.value + size - 1];
		globalMemorySchedule.state = GlobalMemorySchedule.State.Pull;
		currentJob.executionPointer++;
	}

	void _ISA_Memory_Local2Global () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF) return exit();
		if (r1.value > r2.value) return exit();
		UInt size = r2.value - r1.value + 1;
		if (r1.value + size - 1 > 0xFFFF) return exit();
		if (r3.value < currentJob.gmAccessStart) return exit();
		if (r3.value + size - 1 >= currentJob.gmAccessEnd) return exit();
		if (r3.value + size - 1 >= GM_SIZE_E) return exit();
		globalMemorySchedule.source = [r1.value, r2.value];
		globalMemorySchedule.destination = [r3.value, r3.value + size - 1];
		globalMemorySchedule.state = GlobalMemorySchedule.State.Push;
		currentJob.executionPointer++;
	}
	
	void _ISA_Memory_Local2Local () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF) return exit();
		if (r1.value > r2.value) return exit();
		UInt size = r2.value - r1.value + 1;
		if (r1.value + size > 0xFFFF) return exit();
		localMemory[r3.value .. r3.value + size] = localMemory[r1.value .. r1.value + size];
		currentJob.executionPointer++;
	}

	void _ISA_Memory_SetGlobal () {
		if (r1.value < currentJob.gmAccessStart) return exit();
		if (r2.value >= currentJob.gmAccessEnd) return exit();
		if (r2.value >= GM_SIZE_E) return exit();
		if (r1.value > r2.value) return exit();
		globalMemorySchedule.destination = [r1.value, r2.value];
		globalMemorySchedule.replacer = r3.value;
		// schedule a replace operation to be performed by replace()
		globalMemorySchedule.state = GlobalMemorySchedule.State.Replace;
		currentJob.executionPointer++;
	}

	void _ISA_Memory_SetLocal () {
		if (r1.value > 0xFFFF || r2.value > 0xFFFF) return exit();
		if (r1.value > r2.value) return exit();
		localMemory[r1.value .. r2.value + 1].fill(r3.value);
		currentJob.executionPointer++;
	}

	public void sync () {
		if (globalMemorySchedule.state != GlobalMemorySchedule.State.Pull) return;
		if (globalMemorySchedule.destination[0] < currentJob.gmAccessStart) return exit();
		if (globalMemorySchedule.destination[1] > currentJob.gmAccessEnd) return exit();
		if (globalMemorySchedule.source[0] < currentJob.gmAccessStart) return exit();
		if (globalMemorySchedule.source[1] > currentJob.gmAccessEnd) return exit();
		globalMemory[
			globalMemorySchedule.destination[0] .. globalMemorySchedule.destination[1]
		] = globalMemory[
			globalMemorySchedule.source[0] .. globalMemorySchedule.source[1]
		];
		globalMemorySchedule.state = GlobalMemorySchedule.State.None;
	}

	public void pull () {
		if (globalMemorySchedule.state != GlobalMemorySchedule.State.Pull) return;
		if (globalMemorySchedule.destination[0] > globalMemorySchedule.destination[1]) return exit();
		if (globalMemorySchedule.destination[1] > 0xFFFF - globalMemorySchedule.destination[0]) return exit();
		if (globalMemorySchedule.source[0] < currentJob.gmAccessStart) return exit();
		if (globalMemorySchedule.source[1] > currentJob.gmAccessEnd) return exit();
		localMemory[
			globalMemorySchedule.destination[0] .. globalMemorySchedule.destination[1]
		] = globalMemory[
			globalMemorySchedule.source[0] .. globalMemorySchedule.source[1]
		];
		globalMemorySchedule.state = GlobalMemorySchedule.State.None;
	}

	public void push () {
		if (globalMemorySchedule.state != GlobalMemorySchedule.State.Push) return;
		if (globalMemorySchedule.destination[0] < currentJob.gmAccessStart) return exit();
		if (globalMemorySchedule.destination[1] > currentJob.gmAccessEnd) return exit();
		if (globalMemorySchedule.source[0] > globalMemorySchedule.source[1]) return exit();
		if (globalMemorySchedule.source[1] > 0xFFFF - globalMemorySchedule.source[0]) return exit();
		globalMemory[
			globalMemorySchedule.destination[0] .. globalMemorySchedule.destination[1]
		] = localMemory[
			globalMemorySchedule.source[0] .. globalMemorySchedule.source[1]
		];
		globalMemorySchedule.state = GlobalMemorySchedule.State.None;
	}

	public void replace () {
		if (globalMemorySchedule.state != GlobalMemorySchedule.State.Replace) return;
		if (globalMemorySchedule.destination[0] < currentJob.gmAccessStart) return exit();
		if (globalMemorySchedule.destination[1] > currentJob.gmAccessEnd) return exit();
		globalMemory[
			globalMemorySchedule.destination[0] .. globalMemorySchedule.destination[1]
		].fill(globalMemorySchedule.replacer);
	}

	void exit () {
		globalMemory[currentJob.id] = 0;
	}
}

void main () {
	writeln(`
  :: :: ::::. :::::
  :: :: :: :: ::
  :: :: ::::' ::::  :::::::. :: ::
  :: :: :: :: ::    :: :: :: :: ::
  ':::' :: :: ::::: :: :: :: '::::
	`);
	writeln("ISA Version: URE2026A");
	writeln("GM Size: ", GM_SIZE_E / 1024 / 1024, "ME / ", GM_SIZE_E * 8 / 1024 / 1024, "MB");
	writeln("LM Size: ", LM_SIZE_E / 1024,        "KE / ", LM_SIZE_E * 8 / 1024,        "KB");
	Node.start();
}