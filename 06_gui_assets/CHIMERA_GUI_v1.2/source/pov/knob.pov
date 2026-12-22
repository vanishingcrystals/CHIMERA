// knob.pov - CHIMERA hero and small knobs.
// Command-line declares:  KIND (0 = hero 46 mm, 1 = small 21 mm)
//                         ANG  (pointer angle in degrees, 0 = 12 o'clock, clockwise +)
//                         MODE (0 = knob only for +UA sprite, 1 = knob on catcher plane, 2 = plane only)
//                         FRAME_MM (render window, mm)
#version 3.7;
#include "common.inc"
#ifndef (KIND)     #declare KIND = 0; #end
#ifndef (ANG)      #declare ANG = 0; #end
#ifndef (MODE)     #declare MODE = 0; #end
#ifndef (FRAME_MM) #declare FRAME_MM = 54; #end

TopCam(<0,0,0>, FRAME_MM, FRAME_MM)
Lights(<0,0,0>)

// Profile (radius, height) revolved about the axis. Lathe works around +y,
// so the finished knob is rotated to stand along -z (toward the camera).
#if (KIND = 0)
  #declare R_SKIRT = 23.0;  #declare R_BODY = 18.0;  #declare R_INS = 15.2;
  #declare H_TOP = 16.8;    #declare N_FLUTE = 30;   #declare R_FLUTE = 1.55;
  #declare Profile = lathe { cubic_spline 16,
     <0.0,-0.1>, <0.0,0.0>, <23.0,0.0>, <23.0,2.30>, <22.55,3.05>, <21.6,3.30>,
     <19.2,3.40>, <18.0,3.85>, <18.0,15.3>, <17.85,16.25>, <17.3,16.78>, <16.3,16.86>,
     <15.75,16.86>, <15.5,16.70>, <0.0,16.70>, <0.0,16.6> }
#else
  #declare R_SKIRT = 10.5;  #declare R_BODY = 8.8;   #declare R_INS = 6.9;
  #declare H_TOP = 11.9;    #declare N_FLUTE = 20;   #declare R_FLUTE = 0.95;
  #declare Profile = lathe { cubic_spline 16,
     <0.0,-0.1>, <0.0,0.0>, <10.5,0.0>, <10.5,1.40>, <10.25,1.95>, <9.7,2.10>,
     <9.0,2.20>, <8.8,2.55>, <8.8,10.8>, <8.68,11.5>, <8.25,11.86>, <7.55,11.92>,
     <7.25,11.92>, <7.05,11.80>, <0.0,11.80>, <0.0,11.7> }
#end

#declare BodyCut = union {
  #for (i, 0, N_FLUTE-1)
    cylinder { <R_BODY+R_FLUTE*0.22, 0, 0>, <R_BODY+R_FLUTE*0.22, H_TOP+2, 0>, R_FLUTE
               translate <0, (KIND=0 ? 4.4 : 2.9), 0> rotate y*(360/N_FLUTE)*i }
  #end }

#declare Knob = union {
  difference { object { Profile } object { BodyCut } material { M_Phenolic } }
  // cherry index on the insert (inlaid, sits a hair proud so it never z-fights)
  box { <-(KIND=0 ? 0.62 : 0.42), (KIND=0 ? 16.79 : 11.87), (KIND=0 ? 4.4 : 2.0)>,
        < (KIND=0 ? 0.62 : 0.42), (KIND=0 ? 16.83 : 11.91), R_INS - (KIND=0 ? 0.9 : 0.6)>
        material { M_Paint_Cherry } }
  // cream index across the skirt top
  box { <-(KIND=0 ? 0.62 : 0.46), (KIND=0 ? 3.28 : 2.06), R_BODY + (KIND=0 ? 0.9 : 0.25)>,
        < (KIND=0 ? 0.62 : 0.46), (KIND=0 ? 3.42 : 2.24), R_SKIRT - (KIND=0 ? 0.5 : 0.15)>
        material { M_Paint_Cream } }
  rotate x*-90          // lathe +y  →  -z (toward camera); +z of the lathe → +y on screen
  rotate z*(-ANG)       // clockwise on screen for positive ANG
}

// Spun-aluminium insert. Deliberately NOT rotated with the knob: it is radially
// symmetric, and its anisotropic "bow-tie" highlight belongs to the light, not the part.
// Rotating it would turn the highlight with the pointer.
#declare AZ = degrees(atan2(KEY_DIR.y, KEY_DIR.x));     // light azimuth on screen
#declare Insert = difference {
  cylinder { <0,0,-(KIND=0 ? 16.40 : 11.50)>, <0,0,-(KIND=0 ? 16.80 : 11.88)>, R_INS }
  torus { R_INS, (KIND=0 ? 0.30 : 0.20) rotate x*90 translate -z*(KIND=0 ? 16.80 : 11.88) }
  texture {
    pigment { function { pow(abs(cos(atan2(y,x) - radians(AZ))), 10) }
      color_map { [0.00 color srgb <0.56,0.56,0.55>] [0.55 color srgb <0.70,0.70,0.68>] [1.00 color srgb <0.95,0.95,0.93>] } }
    normal  { onion 0.22 scale (KIND=0 ? 0.42 : 0.30) }
    finish  { ambient 0 diffuse 0.62 specular 0.55 roughness 0.008 metallic 0.6 reflection { 0.10 metallic } } }
}

#if (MODE != 2) object { Knob } object { Insert } #end
#if (MODE >= 1)
  plane { z, 0.0001 texture { pigment { color rgb 1 } finish { ambient 0 diffuse 1 } } }
#end
