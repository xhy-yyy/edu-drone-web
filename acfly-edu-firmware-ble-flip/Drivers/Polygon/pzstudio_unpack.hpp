#ifndef PZSTUDIO_UNPACK_H
#define PZSTUDIO_UNPACK_H

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>


typedef enum {
	PZStudio_HeartBase 			= 0x71,
	PZStudio_Unlock 			= 0x2B,
	PZStudio_Picture 			= 0x2C,
	PZStudio_PictureSend		= 0x2D,
	PZStudio_FindLine			= 0x41,
	PZStudio_StopFineLine		= 0xF1,
	PZStudio_SetFindLineLAB		= 0xF2,
	PZStudio_SetAtageID 		= 0xF3,
	PZStudio_FindAtage			= 0xA6,
	PZStudio_ChangeMode			= 0xA0,
	PZStudio_TakeOff			= 0x22,
	PZStudio_Landing			= 0x2F,	
	PZStudio_AtageLanding		= 0x2E,
	PZStudio_Rotate				= 0x25,
	PZStudio_Speed				= 0x28,
	PZStudio_RGB				= 0x26,
	PZStudio_VirtualRC			= 0x27,		//键盘/虚拟双摇杆连续遥控（速度+偏航角速度流，350ms超时自动锁点悬停）
	PZStudio_WayPoint_1			= 0x23,		//方向控制
	PZStudio_WayPoint_2			= 0x24,		//飞航点控制
	PZStudio_WayPoint_3			= 0x51,		//速度控制
	PZStudio_FlyAtage			= 0xA7,
	PZStudio_AtageOffset		= 0x21,
	PZStudio_lock				= 0xF4,
	PZStudio_AtageOffset_xy 	= 0xF5,
	PZStudio_DisOffset_xy 		= 0xF6,
	PZStudio_SetTakeOffHeight	= 0xF7,		//设置编程台默认起飞高度
	PZStudio_ServerAngle		= 0xF8,		//舵机角度
	PZStudio_Send_IRData		= 0xF9,		//发射红外数据
	PZStudio_Goto_Altitude		= 0xA8,		//定点当前位置高度
	PZStudio_ChangeMode_Sub		= 0xA1,
	PZStudio_Flip				= 0x29,		//空中翻滚（0x01后空翻/0x02前空翻/0x03左空翻/0x04右空翻）
	PZStudio_Stunt				= 0x2A,		//连续轨迹特技（1绕圆/2八字/3波浪/4螺旋/5菱形/6陀螺秀，50Hz闭环位置+速度+加速度前馈）
	PZStudio_BleAuth			= 0xE1,		//蓝牙连接密码鉴权与设置（0x01查询/0x02解锁/0x03改密或清除/0x05注销/0x06倒扣+10个0重置密码）
	PZStudio_BleRename			= 0xE2,		//自定义蓝牙广播名 PZ-<suffix>（长度0恢复默认）
}PZStudioCMD;

#define  PZStudioPack_Head1		0xAA
#define  PZStudioPack_Head2		0xFA
#define	 PZStudioPack_End		0xFE

typedef struct __attribute__((packed)) {
	uint8_t head1;
	uint8_t head2;
	uint8_t	cmd;
	uint8_t data[12];
	uint8_t sum;
}PZStudioPack;

typedef struct __attribute__((packed)) {
	uint8_t head1;
	uint8_t head2;
	uint8_t	cmd;
	float data[17];
	uint8_t sum;
}PZStudioHeartBasePack;

void PZStudio_AckFindAtage(uint8_t data);
void PZStudio_Ack(PZStudioCMD cmd, uint8_t data);
void PZStudio_unpack(uint8_t *data,int len);
bool PZStudio_GetVirtualRC(double* vx_fwd, double* vy_left, double* vz_up, double* yaw_rad_s, double* age_s);
void PZStudio_ResetVirtualRC(void);


#endif


