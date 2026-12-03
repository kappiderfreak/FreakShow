/* SPDX-License-Identifier: GPL-2.0-or-later
 * Real D3D11 -> FSV2 -> socket -> JPEG/alpha in an isolated libobs process.
 * Synthetic sources only; no personal OBS instance, profile or scene touched.
 */
#include <winsock2.h>
#define main legacy_gpu_main
#include "obs-plugin-gpu.test.c"
#undef main
obs_module_t *obs_current_module(void) { return NULL; }
static unsigned int fail_allocation_after;
static void *controlled_malloc(size_t size) { if(fail_allocation_after && --fail_allocation_after == 0)return NULL;return malloc(size); }
#define malloc controlled_malloc
#include "../obs-plugin/freakshow-stream.c"
#undef malloc

static unsigned int test_width=1920,test_height=1080;

static void receive_exact(SOCKET s, unsigned char *data, size_t count)
{
	while (count) {
		int got = recv(s, (char *)data, (int)count, 0);
		assert(got > 0);
		data += got;
		count -= (size_t)got;
	}
}
static uint32_t le32(const unsigned char *p)
{
	return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}
static SOCKET subscribe(unsigned short port, const char *uuid, const char *token, int expected)
{
	SOCKET s = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
	assert(s != INVALID_SOCKET);
	DWORD timeout = 4000;
	setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, (char *)&timeout, sizeof timeout);
	struct sockaddr_in addr = {0};addr.sin_family=AF_INET;addr.sin_addr.s_addr=htonl(INADDR_LOOPBACK);addr.sin_port=htons(port);
	assert(connect(s,(struct sockaddr *)&addr,sizeof addr)==0);
	char request[512];int length=snprintf(request,sizeof request,"GET /stream/%s HTTP/1.1\r\nHost: 127.0.0.1\r\nAuthorization: Bearer %s\r\n\r\n",uuid,token);
	assert(send(s,request,length,0)==length);
	char head[1024]={0};size_t n=0;
	while(n<sizeof head-1){receive_exact(s,(unsigned char *)&head[n],1);++n;if(n>=4&&!memcmp(head+n-4,"\r\n\r\n",4))break;}
	char status[32];snprintf(status,sizeof status,"HTTP/1.1 %d",expected);assert(!strncmp(head,status,strlen(status)));
	return s;
}
static unsigned char *receive_packet(SOCKET s, size_t *size)
{
	unsigned char head[64];receive_exact(s,head,sizeof head);assert(!memcmp(head,"FSV2",4));assert(head[4]==2&&head[6]==64);
	uint32_t jpeg=le32(head+20),alpha=le32(head+24);assert(jpeg&&jpeg<=FS_STREAM_MAX_JPEG&&alpha<=FS_STREAM_MAX_ALPHA);
	*size=64+(size_t)jpeg+alpha;unsigned char *packet=malloc(*size);assert(packet);memcpy(packet,head,64);receive_exact(s,packet+64,*size-64);return packet;
}
static void check_packet(const unsigned char *packet, size_t size, bool blue)
{
	unsigned int width=le32(packet+12),height=le32(packet+16),jpeg=le32(packet+20),alpha=le32(packet+24);
	assert(width==test_width&&height==test_height&&size==64+(size_t)jpeg+alpha&&alpha);
	unsigned char *rgba=malloc((size_t)width*height*4),*mask=malloc((size_t)width*height);assert(rgba&&mask);
	tjhandle dec=tj3Init(TJINIT_DECOMPRESS);assert(dec);assert(tj3DecompressHeader(dec,packet+64,jpeg)==0);
	assert(tj3Get(dec,TJPARAM_JPEGWIDTH)==(int)width&&tj3Get(dec,TJPARAM_JPEGHEIGHT)==(int)height);
	assert(tj3Decompress8(dec,packet+64,jpeg,rgba,(int)width*4,TJPF_RGBA)==0);
	unsigned long bytes=(unsigned long)width*height;assert(uncompress(mask,&bytes,packet+64+jpeg,alpha)==0&&bytes==width*height);
	size_t red=100*width+100,green=600*width+1050,gray=100*width+1050,bg=1000*width+1800;
	assert(abs((int)mask[red]-128)<=1&&mask[green]==255&&mask[bg]==0&&abs((int)mask[gray]-128)<=1);
	assert(rgba[red*4+(blue?2:0)]>=250&&rgba[red*4+(blue?0:2)]<=5);
	assert(rgba[green*4+1]>=250&&rgba[green*4]<=5);
	for(unsigned int c=0;c<3;c++)assert(abs((int)rgba[gray*4+c]-128)<=4);
	tj3Destroy(dec);free(rgba);free(mask);
}
static void check_alpha_cache(void)
{
    struct fs_encoder *encoder=fs_encoder_create();assert(encoder);
    unsigned char rgba[16*16*4],decoded_alpha[16*16];
    for(size_t i=0;i<16*16;i++){rgba[i*4]=0;rgba[i*4+1]=188;rgba[i*4+2]=0;rgba[i*4+3]=128;}
    for(unsigned int pass=0;pass<5;pass++){
        if(pass==2)rgba[3]=64;
        assert(fs_encoder_convert(encoder,rgba,16,16));
        if(pass==2){assert(!encoder->alpha_cache_valid);assert(!fs_encoder_build(encoder,0,144,pass,1,1));assert(fs_encoder_convert(encoder,rgba,16,16));assert(!encoder->alpha_cache_valid);}
        struct fs_packet *p=fs_encoder_build(encoder,95,144,pass,1,1);assert(p&&encoder->alpha_cache_valid);
        uint32_t jpeg=le32(p->data+20),alpha=le32(p->data+24);unsigned long n=sizeof decoded_alpha;assert(alpha&&uncompress(decoded_alpha,&n,p->data+64+jpeg,alpha)==0&&n==sizeof decoded_alpha);
        for(size_t i=0;i<16*16;i++)assert(decoded_alpha[i]==rgba[i*4+3]);
        packet_release(p);
    }
    unsigned char larger[32*32*4]={0};fail_allocation_after=3;
    assert(!fs_encoder_convert(encoder,larger,32,32));assert(!encoder->alpha_cache_valid);assert(encoder->width==0&&encoder->height==0);fail_allocation_after=0;
    assert(fs_encoder_convert(encoder,rgba,16,16));assert(!encoder->alpha_cache_valid);
    struct fs_packet *recovered=fs_encoder_build(encoder,95,144,8,1,1);assert(recovered);
    unsigned long recovered_n=sizeof decoded_alpha;assert(uncompress(decoded_alpha,&recovered_n,recovered->data+64+le32(recovered->data+20),le32(recovered->data+24))==0);
    for(size_t i=0;i<16*16;i++)assert(decoded_alpha[i]==rgba[i*4+3]);packet_release(recovered);
    assert(fs_encoder_convert(encoder,rgba,8,32));assert(!encoder->alpha_cache_valid);
    for(size_t i=0;i<16*16;i++)rgba[i*4+3]=255;
    assert(fs_encoder_convert(encoder,rgba,16,16));struct fs_packet *p=fs_encoder_build(encoder,95,144,9,1,1);assert(p&&le32(p->data+8)==0&&le32(p->data+24)==0);packet_release(p);fs_encoder_destroy(encoder);
    puts("Alpha cache: identical/changing masks, failed encode, same-size reshape and opaque transition passed");
}

int main(int argc,char **argv)
{
	assert(argc==3);setvbuf(stdout,NULL,_IONBF,0);check_alpha_cache();base_set_log_handler(test_log,NULL);assert(obs_startup("en-US",NULL,NULL));
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wdeprecated-declarations"
	obs_add_data_path(argv[2]);
#pragma GCC diagnostic pop
	const char *requested_fps=getenv("FS_TEST_SOURCE_FPS");unsigned int source_fps=requested_fps?(unsigned int)atoi(requested_fps):60;assert(source_fps==60||source_fps==144);if(getenv("FS_TEST_ULTRAWIDE")){test_width=3440;test_height=1440;}
	struct obs_video_info video={.graphics_module=argv[1],.fps_num=source_fps,.fps_den=1,.base_width=test_width,.base_height=test_height,.output_width=1280,.output_height=720,.output_format=VIDEO_FORMAT_RGBA,.adapter=0,.gpu_conversion=false,.colorspace=VIDEO_CS_709,.range=VIDEO_RANGE_FULL,.scale_type=OBS_SCALE_BILINEAR};
	assert(obs_reset_video(&video)==OBS_VIDEO_SUCCESS);
	struct obs_source_info fi={.id="freakshow-v2-fixture",.type=OBS_SOURCE_TYPE_INPUT,.output_flags=OBS_SOURCE_VIDEO|OBS_SOURCE_CUSTOM_DRAW|OBS_SOURCE_SRGB,.get_name=fixture_name,.create=fixture_create,.destroy=fixture_destroy,.get_width=fixture_width,.get_height=fixture_height,.video_render=fixture_draw};obs_register_source(&fi);
	obs_scene_t *sentinel=obs_scene_create("V2 sentinel"),*scene=obs_scene_create("V2 transparent fixture");assert(scene&&sentinel);obs_set_output_source(0,obs_scene_get_source(sentinel));
	obs_source_t *red=obs_source_create(fi.id,"V2 red",NULL,NULL);obs_data_t *settings=obs_data_create();obs_data_set_bool(settings,"green",true);obs_source_t *green=obs_source_create(fi.id,"V2 green",settings,NULL);obs_data_set_bool(settings,"green",false);obs_data_set_bool(settings,"gray",true);obs_source_t *gray=obs_source_create(fi.id,"V2 gray",settings,NULL);obs_data_release(settings);assert(red&&green&&gray);
	obs_sceneitem_t *ri=obs_scene_add(scene,red),*gi=obs_scene_add(scene,green),*yi=obs_scene_add(scene,gray);struct vec2 pos;vec2_set(&pos,64,64);obs_sceneitem_set_pos(ri,&pos);vec2_set(&pos,960,540);obs_sceneitem_set_pos(gi,&pos);vec2_set(&pos,960,64);obs_sceneitem_set_pos(yi,&pos);
	assert(fs_stream_init());obs_add_tick_callback(fs_stream_tick,NULL);
	WSADATA wsa;assert(WSAStartup(MAKEWORD(2,2),&wsa)==0);SOCKET reserve=socket(AF_INET,SOCK_STREAM,IPPROTO_TCP);struct sockaddr_in addr={0};addr.sin_family=AF_INET;addr.sin_addr.s_addr=htonl(INADDR_LOOPBACK);assert(bind(reserve,(struct sockaddr *)&addr,sizeof addr)==0);int len=sizeof addr;assert(getsockname(reserve,(struct sockaddr *)&addr,&len)==0);unsigned short port=ntohs(addr.sin_port);closesocket(reserve);
	const char *token="0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";
	obs_data_t *request=obs_data_create(),*reply=obs_data_create();obs_data_set_bool(request,"enabled",true);obs_data_set_string(request,"bindAddress","127.0.0.1");obs_data_set_int(request,"port",port);obs_data_set_string(request,"token",token);obs_data_set_int(request,"fps",144);obs_data_set_int(request,"quality",95);obs_data_set_int(request,"maxWidth",test_width);obs_data_set_int(request,"maxHeight",test_height);configure_transport(request,reply,NULL);assert(obs_data_get_bool(reply,"ok"));
	const char *uuid=obs_source_get_uuid(obs_scene_get_source(scene));SOCKET bad=subscribe(port,uuid,"ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff",401);closesocket(bad);
	SOCKET client=subscribe(port,uuid,token,200);size_t size;unsigned char *packet=receive_packet(client,&size);check_packet(packet,size,false);assert(le32(packet+48)==144);
	FILE *fixture=fopen("v2-alpha.fsv","wb");assert(fixture&&fwrite(packet,1,size,fixture)==size);fclose(fixture);free(packet);
	ULONGLONG started=GetTickCount64();unsigned int count=0;while(GetTickCount64()-started<2500){packet=receive_packet(client,&size);free(packet);count++;}double fps=count*1000.0/(GetTickCount64()-started);assert(fps>=15&&fps<=source_fps+5);printf("FSV2 actual socket delivery (target144): %.1f FPS at %ux%u, RGB4:4:4 + lossless alpha (isolated synthetic GPU scene)\n",fps,test_width,test_height);
	InterlockedExchange(&phase,1);Sleep(300);bool changed=false;for(int i=0;i<30;i++){packet=receive_packet(client,&size);if(i==29){check_packet(packet,size,true);changed=true;}free(packet);}assert(changed);
	obs_source_t *current=obs_get_output_source(0);assert(current==obs_scene_get_source(sentinel));obs_source_release(current);
	SOCKET slow=subscribe(port,uuid,token,200);Sleep(400);obs_data_set_int(request,"maxWidth",1280);obs_data_set_int(request,"maxHeight",720);configure_transport(request,reply,NULL);assert(obs_data_get_bool(reply,"ok"));closesocket(client);closesocket(slow);client=subscribe(port,uuid,token,200);packet=receive_packet(client,&size);assert(le32(packet+12)==1280&&le32(packet+16)==(unsigned int)(test_height*1280.0/test_width));free(packet);
	ULONGLONG stopping=GetTickCount64();obs_remove_tick_callback(fs_stream_tick,NULL);fs_stream_shutdown();assert(GetTickCount64()-stopping<3000);closesocket(client);WSACleanup();obs_data_release(request);obs_data_release(reply);
	obs_set_output_source(0,NULL);obs_source_remove(obs_scene_get_source(scene));obs_source_remove(obs_scene_get_source(sentinel));
	obs_source_release(red);obs_source_release(green);obs_source_release(gray);obs_scene_release(scene);obs_scene_release(sentinel);
	obs_queue_task(OBS_TASK_GRAPHICS,drain_task,NULL,true);obs_queue_task(OBS_TASK_DESTROY,drain_task,NULL,true);obs_shutdown();assert(!logged_errors);
	puts("FSV2 GPU alpha/color, full resolution, live change, token rejection, resize/reconfigure, slow viewer and bounded shutdown passed");return 0;
}
