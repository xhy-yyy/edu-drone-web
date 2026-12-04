
/*********************************  COPYRIGHT 2015 --------  *********  BEGIN OF FILE  ********************************/

/**********************************************************************
* file           : frame.h
* author         : --
* version        : --
* date           : 2015-03-12
* brief          : Header for frame.c module
* Description    : --
**********************************************************************/

/* Define to prevent recursive inclusion ----------------------------*/
#ifndef __FRAME_H
#define __FRAME_H

/* Includes  == 文件包含 --------------------------------------------*/
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include <stdint.h>


#ifdef __cplusplus
extern "C"{
#endif

/* Private typedef    ==  私有类型 ----------------------------------*/
/* Private define     ==  私有定义 ----------------------------------*/
typedef uint16_t(*FRAME_VALIDATE)(uint8_t *frame_buf, uint16_t remaining_length);

typedef  struct
{
	uint8_t *buffer;
	uint16_t head;
	uint16_t count;
	uint16_t BUFFERLENGTH;
	FRAME_VALIDATE ValidateFrame;
} FrameBufferStr;


/* Private macro      ==  私有宏 ------------------------------------*/
/* Private variables  ==  私有变量 ----------------------------------*/



/* Private function prototypes  ==  私有函数声明 --------------------*/
void Init_Frame_Buffer(FrameBufferStr *frame, uint16_t buffer_length, FRAME_VALIDATE validate_proc);
void Deinit_Frame_Buffer(FrameBufferStr *frame);
void Append_Frame_Buffer(FrameBufferStr *frame, uint8_t *input, uint16_t length);
void Append_Frame_Clean(FrameBufferStr *frame);


#ifdef __cplusplus
}
#endif

/* Define to prevent recursive inclusion ----------------------------*/
#endif /* __FRAME_H */




/*********************************  COPYRIGHT 2015 --------  *********  END OF FILE  **********************************/
