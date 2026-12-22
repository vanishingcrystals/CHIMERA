// panel.pov - CHIMERA 4U faceplate: plate, rack slots, rail, screws, hero collars,
// display bezel/recess and data plate. Spec y-down is negated to POV y-up.
// Declares:  MASK (0 = beauty light-map render, 1 = paint mask: plate = white, else black)
#version 3.7;
#include "common.inc"
#include "shapes.inc"
#include "layout.inc"
#declare M_ScrewSteel = material { texture { pigment { color srgb <0.78,0.78,0.76> }
  finish { ambient 0 diffuse 0.55 specular 0.85 roughness 0.004 metallic 0.55 reflection { 0.18 metallic } brilliance 1.4 } } }
#ifndef (MASK) #declare MASK = 0; #end

#declare PW = 1255/2.6;   // px-snapped panel width  (482.69 mm)
#declare PH = 460/2.6;    // px-snapped panel height (176.92 mm)
#declare C  = <PW/2, -PH/2, 0>;
TopCam(C, PW, PH)
#if (MASK = 0) Lights(C) #end


// ---- materials, or flat mask colours ----
#if (MASK = 1)
  #declare T_PLATE = texture { pigment { color rgb 1 } finish { ambient 0 emission 1 diffuse 0 } }
  #declare T_OTHER = texture { pigment { color rgb 0 } finish { ambient 0 emission 1 diffuse 0 } }
#else
  #declare T_PLATE = texture { pigment { color rgb 0.80 } normal { granite 0.05 scale 0.85 }
                                finish { ambient 0 diffuse 0.86 specular 0.07 roughness 0.09 } }
#end

// ---- faceplate with slots and display recess ----
#declare SlotCut = union {
  #for (sx, 0, 1) #for (sy, 0, 1)
    #local cx = (sx = 0 ? 8.75 : 473.85); #local cy = (sy = 0 ? 21.825 : 155.175);
    union { box { <cx-1.75, -(cy+3.25), -2>, <cx+1.75, -(cy-3.25), 9> }
            cylinder { <cx-1.75, -cy, -2>, <cx-1.75, -cy, 9>, 3.25 }
            cylinder { <cx+1.75, -cy, -2>, <cx+1.75, -cy, 9>, 3.25 } }
  #end #end }

#declare Recess = union {          // window wells: through the bezel and 1.0 mm into the plate
  object { Round_Box(<R_SCREEN[0], -R_SCREEN[3], -6>, <R_SCREEN[2], -R_SCREEN[1], 1.0>, 0.6, 0) }
  object { Round_Box(<R_GR_WIN[0], -R_GR_WIN[3], -6>, <R_GR_WIN[2], -R_GR_WIN[1], 1.0>, 0.6, 0) } }

difference {
  object { Round_Box(<0, -PH, 0>, <PW, 0, 3.0>, 0.8, 0) }
  object { SlotCut }
  object { Recess }
  #if (MASK = 1) texture { T_PLATE } #else texture { T_PLATE } #end
}

// rack rail behind the slots (only visible through the crescent the screw leaves)
plane { z, 3.6 #if (MASK = 1) texture { T_OTHER } #else
  texture { pigment { color srgb <0.24,0.24,0.23> } normal { bumps 0.2 scale 0.3 }
            finish { ambient 0 diffuse 0.5 specular 0.3 roughness 0.02 metallic 0.5 } } #end }

// ---- display: bezel, glass floor ----
difference {
  object { Round_Box(<R_BEZEL[0], -R_BEZEL[3], -2.2>, <R_BEZEL[2], -R_BEZEL[1], 0.2>, 1.1, 0) }
  object { Recess }
  #if (MASK = 1) texture { T_OTHER } #else material { M_Bezel } #end
}
// screen floor: neutral dark glass. Python repaints the visible screen exactly; this
// render contributes the inner-wall shadows and edge light.
box { <R_SCREEN[0]-0.5, -R_SCREEN[3]-0.5, 0.95>, <R_GR_WIN[2]+0.5, -R_GR_WIN[1]+0.5, 1.0>
  #if (MASK = 1) texture { T_OTHER } #else
  texture { pigment { color srgb <0.11,0.105,0.10> } finish { ambient 0 diffuse 0.6 specular 0.6 roughness 0.004 reflection 0.05 } } #end }

// ---- hero collars: turned aluminium washers, light-locked streak ----
#declare AZ = degrees(atan2(KEY_DIR.y, KEY_DIR.x));
#macro Collar(cx, cy)
  difference {
    cylinder { <cx, -cy, 0.0>, <cx, -cy, -0.75>, 27.5 }
    torus { 27.5, 0.32 rotate x*90 translate <cx, -cy, -0.75> }
    #if (MASK = 1) texture { T_OTHER } #else
    texture {
      pigment { function { pow(abs(cos(atan2(y, x) - radians(AZ))), 8) }
        color_map { [0 color srgb <0.60,0.60,0.585>] [0.6 color srgb <0.72,0.72,0.70>] [1 color srgb <0.93,0.93,0.91>] }
        translate <cx, -cy, 0> }
      normal { onion 0.20 scale 0.45 translate <cx, -cy, 0> }
      finish { ambient 0 diffuse 0.62 specular 0.5 roughness 0.008 metallic 0.6 reflection { 0.08 metallic } } } #end
  }
#end
Collar(C_INPUT.x, C_INPUT.y)
Collar(C_CEILING.x, C_CEILING.y)

// ---- data plate: brushed aluminium, two domed rivets ----
#declare DP = R_PLATE
object { Round_Box(<DP[0], -DP[3], -0.55>, <DP[2], -DP[1], 0.0>, 0.25, 0)
  #if (MASK = 1) texture { T_OTHER } #else
  texture { pigment { color srgb <0.78,0.775,0.75> } normal { bumps 0.08 scale <3.0, 0.015, 0.015> }
            finish { ambient 0 diffuse 0.62 specular 0.45 roughness 0.015 metallic 0.5 reflection { 0.10 metallic } } } #end }
#for (i, 0, 1)
  sphere { <(i = 0 ? DP[0] + 3.0 : DP[2] - 3.0), -(DP[1] + DP[3])/2, 0.35>, 1.15
    scale <1, 1, 0.75>
    #if (MASK = 1) texture { T_OTHER } #else material { M_ScrewSteel } #end }
#end

// ---- rack screws: ISO 7380 M6 button head, hex socket, offset in their slots ----
#declare ScrewHead = difference {
  intersection { sphere { <0,0,2.53>, 5.83 } plane { z, 0 } }
  prism { linear_sweep linear_spline -4.0, 0.5, 7,
          <2.309,0>, <1.155,2>, <-1.155,2>, <-2.309,0>, <-1.155,-2>, <1.155,-2>, <2.309,0>
          rotate x*90 }
}
#declare SCR = array[4][3] {   // spec cx, cy, socket angle  (slot offsets chosen by hand)
  { 8.75 - 1.4, 21.825 + 0.3, 17 }, { 8.75 - 0.9, 155.175 - 0.2, 41 },
  { 473.85 + 1.2, 21.825 - 0.2, 4 }, { 473.85 + 1.6, 155.175 + 0.25, 33 } }
#for (i, 0, 3)
  object { ScrewHead rotate z*SCR[i][2] translate <SCR[i][0], -SCR[i][1], 0>
    #if (MASK = 1) texture { T_OTHER } #else material { M_ScrewSteel } #end }
#end
