#version 450
layout(set=0,binding=0,std140) uniform Frame {
    vec4 box;
    vec4 motion;
};
layout(location=0) out vec4 outColor;
float rounded(vec2 p,vec2 b,float r){
    vec2 q=abs(p)-b+r;
    return length(max(q,0.))+min(max(q.x,q.y),0.)-r;
}
float hash(vec2 p) {
    return fract(sin(dot(p,vec2(12.9898,78.233)))*43758.545);
}
float ridge(float x,float seed){
    return sin(4.*x+seed)*.074+sin(11.*x+seed)*.029+
           sin(29.*x-3.*seed)*.009+sin(99.*x+seed)*.002;
}
void main(){
    vec2 p=(gl_FragCoord.xy-box.xy-.5*box.zw)/box.w;
    vec2 tilt=motion.xy;
    vec2 halfSize=.5*box.zw/box.w;
    float aa=1./box.w;
    vec3 bg=vec3(.055,.058,.085)+vec3(.055,.06,.11)*exp(-2.5*dot(p,p));
    p/=(1.+.14*dot(p,tilt))*(1.+.065*motion.z);
    float d=rounded(p,halfSize,.044);
    bg*=1.-.64*exp(-12.*max(0.,rounded(p-vec2(.01,.035),halfSize,.044)));
    vec2 uv=p+.5;
    vec3 sky=mix(vec3(.11,.12,.29),vec3(.67,.48,.78),smoothstep(0.,.48,uv.y));
    sky=mix(sky,vec3(1.,.68,.44),smoothstep(.38,.67,uv.y));
    vec2 star=(uv-.01*tilt)*65.;
    sky+=step(.965,hash(floor(star)))*.77*(1.-smoothstep(.015,.085,length(fract(star)-.5)));
    vec2 sun=uv-vec2(.55,.43)-tilt*.018;
    sky+=vec3(.32,.15,.028)*exp(-9.*length(sun));
    sky=mix(sky,vec3(1.,.93,.72),1.-smoothstep(.124-aa,.124+aa,length(sun)));
    vec3 ink=sky;
    for(int i=0;i<5;i++){
        float t=float(i)/4.;
        vec2 q=uv-.045*tilt*t;
        float edge=.56+.32*t+ridge(q.x,1.5+4.2*t);
        vec3 land=mix(vec3(.63,.34,.54),vec3(.042,.064,.15),sqrt(t));
        land+=max(0.,q.y-edge)*.22;
        ink=mix(ink,land,smoothstep(edge-aa,edge+aa,q.y));
    }
    float glint=dot(p-.35*tilt,vec2(.85,.46));
    vec3 foil=.55+.45*cos(12.*glint+vec3(0.,2.,4.));
    ink+=.15*foil*exp(-50.*glint*glint);
    ink=mix(ink,vec3(.97,.84,.66),.65*(1.-smoothstep(0.,aa*1.4,abs(d+.017))));
    ink+=.024*(hash(gl_FragCoord.xy)-.5);
    outColor=vec4(mix(ink,bg,smoothstep(-aa,aa,d)),1.);
}
