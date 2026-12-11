layout(local_size_x = 8, local_size_y = 8) in;
#include "/lib/FrontFog.glsl"

#ifndef TAA_ENABLED
    #define LUMI_FSR_PREPARE_DIRECT_HDR
#endif
#if DEBUG_VIEW == 4
    #define LUMI_FSR_PREPARE_DEBUG_OUTPUT
#endif
#include "/fx/program/passes/PrepareFsrInputs.glsl"

void main() {
    prepareFsrInputs();
}
