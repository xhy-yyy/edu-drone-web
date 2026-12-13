#ifndef BLOCK_CTRL_H
#define BLOCK_CTRL_H

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>


typedef struct{
	uint8_t fun_cmd[50];
	int cmd_len;
}Block_Fun_Ord_t;


typedef struct{
	int32_t  step;
	uint32_t time_remaining;
	int8_t   m1_dir;
	int8_t   m2_dir;
}Block_Motor_Ctrl;






int Init_Block_Cmd_List(void);
void Parser_Block_Funtion(uint8_t * cmd_list, uint32_t len);
void Parser_Block_Cmd(uint8_t *cmd_list,uint32_t len);
//void car_ctrl(void);
void car_stop_all(void);



#endif


