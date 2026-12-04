#ifndef BLOCK_CTRL_DEV_H
#define BLOCK_CTRL_DEV_H
#include <stdio.h>
#include "block_ctrl.hpp"



#define BLOCK_PI     3.1415926535f



#define BLOCK_MOTOR_SPEED   100


typedef struct{
	/* 程序运行状态 */
	/* 每个指令动作需要分解成多个小动作控制逻辑时，由state控制 */
	uint8_t  state;
	/* 程序运行计数 */
	uint16_t cnt;
	/*参数*/
	union{
		
		uint32_t arg_all;
		struct {
			uint8_t arg1;
			uint8_t arg2;
			uint8_t arg3;
			uint8_t arg4;
		}arg;
	};
	/* 程序运行延时计数 */
	uint32_t delay;
	/* 条件判断成立的标记，这里只有阻塞指令才使用到,一般不需要关注 */
	uint32_t condition_flag;
} Block_Process_ctrl_t;






typedef struct{
	uint8_t r;
	uint8_t g;
	uint8_t b;
}Block_Eyes_t;



typedef struct{
	int16_t motor1_speed;
	int16_t motor2_speed;
}Block_Speed_Ctrl_t;
int Block_Car_Advance(Block_Process_ctrl_t *process_ctrl, Block_Motor_Ctrl * conf_stack);
int Block_Car_Retreat(Block_Process_ctrl_t *process_ctrl, Block_Motor_Ctrl * conf_stack);
int Block_Move_Left(Block_Process_ctrl_t *process_ctrl, Block_Motor_Ctrl * conf_stack);

int Block_Move_Right(Block_Process_ctrl_t *process_ctrl, Block_Motor_Ctrl * conf_stack);

int Block_Move_Up(Block_Process_ctrl_t *process_ctrl, Block_Motor_Ctrl * conf_stack);

int Block_Move_Down(Block_Process_ctrl_t *process_ctrl, Block_Motor_Ctrl * conf_stack);

int Block_Souch_Qr(Block_Process_ctrl_t *process_ctrl, Block_Motor_Ctrl * conf_stack);

int Block_Car_Motor_Speed(Block_Process_ctrl_t *process_ctrl);
int Block_Turn_Right_Angle(Block_Process_ctrl_t *process_ctrl, Block_Motor_Ctrl * conf_stack);
int Block_Turn_Left_Angle(Block_Process_ctrl_t *process_ctrl, Block_Motor_Ctrl * conf_stack);
int  Block_Car_Trumpet(Block_Process_ctrl_t *process_ctrl);
int  Block_Car_Player(Block_Process_ctrl_t *process_ctrl,int progress);


int Block_Servo_Turn(Block_Process_ctrl_t *process_ctrl);
int Block_Car_Delay(Block_Process_ctrl_t *process_ctrl);
int Block_Obstruct(Block_Process_ctrl_t *process_ctrl);
int Block_Car_Send_Msg(Block_Process_ctrl_t *process_ctrl);
int Block_Car_Recv_Msg(Block_Process_ctrl_t *process_ctrl);
int  Block_Car_Blink(Block_Process_ctrl_t *process_ctrl);
void Block_Led_On(void);
void Block_Led_Off(void);

int Block_Eyes_Set_Color(uint8_t r,uint8_t g, uint8_t b);
int Block_Gpio_Ctrl(Block_Process_ctrl_t *process_ctrl);




void Block_Stop_All_Action(void);


int get_distance_state ();
void set_distance(float distance);



#endif
